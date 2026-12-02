"""Remote missing/found repository matching."""

from __future__ import annotations

import uuid
from dataclasses import dataclass

import numpy as np
from sqlalchemy import or_, select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import Session

from app.config import get_settings
from app.connection_service import (
    MatchPushAlert,
    ensure_connection_for_match,
    send_match_push_alerts,
)
from app.face_engine import DetectedFace, get_engine
from app.models import CaseAccount, CaseFace, CaseMatch, CaseRecord
from app.schemas import (
    CaseCandidate,
    CaseMatchesResponse,
    CasePhotoOut,
    CaseSearchResult,
    CaseType,
    OwnedCaseListResponse,
    OwnedCaseOut,
)
from app.storage import get_store


@dataclass(frozen=True)
class CaseHit:
    case_id: uuid.UUID
    face_id: uuid.UUID
    subject_label: str
    image_key: str
    score: float


@dataclass(frozen=True)
class CasePhoto:
    image_bytes: bytes
    face: DetectedFace
    content_type: str = "image/jpeg"


def opposite_case_type(case_type: CaseType) -> CaseType:
    return CaseType.found if case_type == CaseType.missing else CaseType.missing


def decide_case_match(score: float | None) -> str:
    settings = get_settings()
    if score is None or score < settings.review_threshold:
        return "no_match"
    if score < settings.match_threshold:
        return "review"
    return "match"


def create_case(
    db: Session,
    *,
    case_type: CaseType,
    subject_label: str,
    image_bytes: bytes,
    face: DetectedFace,
    content_type: str,
    account_id: uuid.UUID,
) -> tuple[CaseRecord, CaseFace]:
    case, faces = create_case_with_faces(
        db,
        case_type=case_type,
        subject_label=subject_label,
        photos=[
            CasePhoto(
                image_bytes=image_bytes,
                face=face,
                content_type=content_type,
            )
        ],
        account_id=account_id,
    )
    return case, faces[0]


def create_case_with_faces(
    db: Session,
    *,
    case_type: CaseType,
    subject_label: str,
    photos: list[CasePhoto],
    account_id: uuid.UUID,
    case_id: uuid.UUID | None = None,
) -> tuple[CaseRecord, list[CaseFace]]:
    if not photos:
        raise ValueError("at least one case photo is required")

    case = CaseRecord(
        id=case_id or uuid.uuid4(),
        case_type=case_type.value,
        subject_label=subject_label.strip() or "Photo submission",
        status="active",
    )
    db.add(case)
    db.flush()
    db.add(CaseAccount(case_id=case.id, account_id=account_id))

    store = get_store()
    case_faces: list[CaseFace] = []
    for photo in photos:
        key = f"cases/{case.id}/{uuid.uuid4()}.jpg"
        store.put(key, photo.image_bytes, content_type=photo.content_type)
        case_face = CaseFace(
            case_id=case.id,
            case_type=case_type.value,
            image_key=key,
            bbox=list(photo.face.bbox),
            det_score=photo.face.det_score,
            quality=photo.face.quality.score,
            model_tag=get_engine().model_tag,
            embedding=photo.face.embedding.tolist(),
        )
        db.add(case_face)
        case_faces.append(case_face)
    db.commit()
    db.refresh(case)
    for case_face in case_faces:
        db.refresh(case_face)
    return case, case_faces


def combine_case_search_results(
    results: list[CaseSearchResult],
    *,
    top_k: int,
) -> CaseSearchResult:
    if not results:
        return CaseSearchResult(
            decision="no_match",
            threshold=get_settings().match_threshold,
            results=[],
        )

    decision_rank = {"no_match": 0, "review": 1, "match": 2}
    decision = max(
        (result.decision for result in results),
        key=lambda value: decision_rank.get(value, 0),
    )
    best_by_case: dict[uuid.UUID, CaseCandidate] = {}
    for result in results:
        for candidate in result.results:
            existing = best_by_case.get(candidate.case_id)
            if existing is None or candidate.score > existing.score:
                best_by_case[candidate.case_id] = candidate

    candidates = sorted(
        best_by_case.values(),
        key=lambda candidate: candidate.score,
        reverse=True,
    )[:top_k]
    return CaseSearchResult(
        decision=decision,
        threshold=results[0].threshold,
        results=candidates,
    )


def search_opposite_cases(
    db: Session,
    *,
    case: CaseRecord,
    face: CaseFace,
    embedding: np.ndarray,
    top_k: int,
) -> CaseSearchResult:
    store = get_store()
    hits = find_opposite_case_hits(
        db,
        case_type=CaseType(case.case_type),
        embedding=embedding,
        top_k=top_k,
    )
    decision = decide_case_match(hits[0].score if hits else None)
    _persist_candidates(db, case=case, face=face, hits=hits, source="immediate")
    review_threshold = get_settings().review_threshold
    reviewable_hits = [hit for hit in hits if hit.score >= review_threshold]

    return CaseSearchResult(
        decision=decision,
        threshold=get_settings().match_threshold,
        results=[
            CaseCandidate(
                case_id=hit.case_id,
                subject_label=hit.subject_label,
                score=hit.score,
                image_url=store.presigned_url(hit.image_key),
            )
            for hit in reviewable_hits
        ],
    )


def find_opposite_case_hits(
    db: Session,
    *,
    case_type: CaseType,
    embedding: np.ndarray,
    top_k: int,
) -> list[CaseHit]:
    target_type = opposite_case_type(case_type)
    rows = db.execute(
        text(
            """
            SELECT cf.id AS face_id, cf.case_id, c.subject_label, cf.image_key,
                   1 - (cf.embedding <=> CAST(:query AS vector)) AS score
            FROM case_face cf
            JOIN case_record c ON c.id = cf.case_id
            WHERE cf.model_tag = :model_tag
              AND cf.case_type = :target_type
              AND c.status = 'active'
            ORDER BY cf.embedding <=> CAST(:query AS vector)
            LIMIT :limit
            """
        ),
        {
            "query": _to_vector_literal(embedding),
            "model_tag": get_engine().model_tag,
            "target_type": target_type.value,
            "limit": top_k * 5,
        },
    ).mappings()

    best_by_case: dict[uuid.UUID, CaseHit] = {}
    for row in rows:
        hit = CaseHit(
            case_id=row["case_id"],
            face_id=row["face_id"],
            subject_label=row["subject_label"],
            image_key=row["image_key"],
            score=float(row["score"]),
        )
        existing = best_by_case.get(hit.case_id)
        if existing is None or hit.score > existing.score:
            best_by_case[hit.case_id] = hit

    return sorted(best_by_case.values(), key=lambda item: item.score, reverse=True)[:top_k]


def persist_case_hits(
    db: Session,
    *,
    case: CaseRecord,
    face: CaseFace,
    hits: list[CaseHit],
) -> None:
    _persist_candidates(db, case=case, face=face, hits=hits, source="reconciliation")


def list_case_matches(db: Session, case: CaseRecord) -> CaseMatchesResponse:
    matches = db.scalars(
        select(CaseMatch)
        .where(
            or_(
                CaseMatch.missing_case_id == case.id,
                CaseMatch.found_case_id == case.id,
            )
        )
        .order_by(CaseMatch.score.desc())
    ).all()
    store = get_store()
    results: list[CaseCandidate] = []
    for match in matches:
        requested_is_missing = match.missing_case_id == case.id
        other_case_id = match.found_case_id if requested_is_missing else match.missing_case_id
        other_face_id = match.found_face_id if requested_is_missing else match.missing_face_id
        other_case = db.get(CaseRecord, other_case_id)
        other_face = db.get(CaseFace, other_face_id)
        if other_case is None or other_face is None or other_case.status != "active":
            continue
        results.append(
            CaseCandidate(
                case_id=other_case.id,
                subject_label=other_case.subject_label,
                score=match.score,
                image_url=store.presigned_url(other_face.image_key),
            )
        )
    return CaseMatchesResponse(case_id=case.id, results=results)


def list_owned_cases(
    db: Session,
    *,
    account_id: uuid.UUID,
) -> OwnedCaseListResponse:
    owned_case_ids = (
        select(CaseAccount.case_id).where(CaseAccount.account_id == account_id).scalar_subquery()
    )
    cases = db.scalars(
        select(CaseRecord)
        .where(CaseRecord.id.in_(owned_case_ids))
        .order_by(CaseRecord.created_at.desc())
    ).all()
    store = get_store()
    results: list[OwnedCaseOut] = []
    for case in cases:
        matches = db.scalars(
            select(CaseMatch)
            .where(
                or_(
                    CaseMatch.missing_case_id == case.id,
                    CaseMatch.found_case_id == case.id,
                )
            )
            .order_by(CaseMatch.score.desc())
        ).all()
        photos = sorted(case.faces, key=lambda face: face.created_at)
        my_image_url = None
        other_image_url = None
        if matches:
            best_match = matches[0]
            is_missing = best_match.missing_case_id == case.id
            my_face_id = best_match.missing_face_id if is_missing else best_match.found_face_id
            other_face_id = best_match.found_face_id if is_missing else best_match.missing_face_id
            my_face = db.get(CaseFace, my_face_id)
            other_face = db.get(CaseFace, other_face_id)
            if my_face is not None and other_face is not None:
                my_image_url = store.presigned_url(my_face.image_key)
                other_image_url = store.presigned_url(other_face.image_key)
        results.append(
            OwnedCaseOut(
                id=case.id,
                case_type=CaseType(case.case_type),
                subject_label=case.subject_label,
                status=case.status,
                created_at=case.created_at,
                match_count=len(matches),
                match_state="potential_match" if matches else "searching",
                photos=[
                    CasePhotoOut(
                        id=face.id,
                        image_url=store.presigned_url(face.image_key),
                        quality=face.quality,
                        created_at=face.created_at,
                    )
                    for face in photos
                ],
                my_image_url=my_image_url,
                other_image_url=other_image_url,
            )
        )
    return OwnedCaseListResponse(results=results)


def delete_case(db: Session, case: CaseRecord) -> None:
    keys = [face.image_key for face in case.faces]
    db.delete(case)
    db.commit()
    get_store().delete(keys)


def _persist_candidates(
    db: Session,
    *,
    case: CaseRecord,
    face: CaseFace,
    hits: list[CaseHit],
    source: str,
) -> None:
    settings = get_settings()
    candidate_pairs: list[tuple[uuid.UUID, uuid.UUID]] = []
    push_alerts: dict[
        tuple[uuid.UUID, uuid.UUID, uuid.UUID],
        MatchPushAlert,
    ] = {}
    for hit in hits:
        if hit.score < settings.review_threshold:
            continue
        if case.case_type == CaseType.missing.value:
            missing_case_id = case.id
            found_case_id = hit.case_id
            missing_face_id = face.id
            found_face_id = hit.face_id
        else:
            missing_case_id = hit.case_id
            found_case_id = case.id
            missing_face_id = hit.face_id
            found_face_id = face.id

        statement = insert(CaseMatch).values(
            missing_case_id=missing_case_id,
            found_case_id=found_case_id,
            missing_face_id=missing_face_id,
            found_face_id=found_face_id,
            score=hit.score,
            decision=decide_case_match(hit.score),
            model_tag=get_engine().model_tag,
        )
        statement = statement.on_conflict_do_update(
            constraint="case_match_pair_model_key",
            set_={
                "missing_face_id": missing_face_id,
                "found_face_id": found_face_id,
                "score": hit.score,
                "decision": decide_case_match(hit.score),
                "updated_at": text("now()"),
            },
            where=CaseMatch.score < hit.score,
        )
        db.execute(statement)
        candidate_pairs.append((missing_case_id, found_case_id))
    db.flush()
    for missing_case_id, found_case_id in candidate_pairs:
        match = db.scalar(
            select(CaseMatch).where(
                CaseMatch.missing_case_id == missing_case_id,
                CaseMatch.found_case_id == found_case_id,
                CaseMatch.model_tag == get_engine().model_tag,
            )
        )
        if match is not None:
            for alert in ensure_connection_for_match(db, match, source=source):
                push_alerts[
                    (
                        alert.connection_id,
                        alert.account_id,
                        alert.installation_id,
                    )
                ] = alert
    db.commit()
    send_match_push_alerts(db, list(push_alerts.values()))


def _to_vector_literal(embedding: np.ndarray) -> str:
    return "[" + ",".join(f"{value:.8f}" for value in np.asarray(embedding, dtype=np.float32)) + "]"
