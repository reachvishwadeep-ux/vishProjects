import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'matcher.dart';

class RemoteMatcher extends Matcher {
  RemoteMatcher({
    required this.baseUrl,
    http.Client? client,
    this.tokenProvider,
    this.installationIdProvider,
    this.onAuthenticationFailure,
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  final Future<String?> Function()? tokenProvider;
  final Future<String> Function()? installationIdProvider;
  final Future<void> Function()? onAuthenticationFailure;

  @override
  String get name => 'ArcFace (remote service)';

  @override
  Future<MatchOutcome> match({
    required Uint8List probe,
    required List<StoredImage> gallery,
    required CaseType caseType,
    required String fileName,
    int topK = 5,
  }) {
    return matchPhotos(
      photos: [MatchPhoto(bytes: probe, fileName: fileName)],
      gallery: gallery,
      caseType: caseType,
      topK: topK,
    );
  }

  @override
  Future<MatchOutcome> matchPhotos({
    required List<MatchPhoto> photos,
    required List<StoredImage> gallery,
    required CaseType caseType,
    int topK = 5,
    String? submissionId,
  }) async {
    if (photos.isEmpty || photos.length > 5) {
      throw const RemoteRecognitionException(
        'Choose between 1 and 5 photos for this person.',
      );
    }
    final stopwatch = Stopwatch()..start();
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/v1/cases'),
    )
      ..fields['case_type'] = caseType.name
      ..fields['subject_label'] = _subjectLabel(caseType)
      ..fields['top_k'] = topK.toString();
    for (final photo in photos) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'images',
          photo.bytes,
          filename: photo.fileName,
        ),
      );
    }
    if (submissionId != null) {
      request.headers['X-Submission-ID'] = submissionId;
    }
    final accessToken = await tokenProvider?.call();
    if (tokenProvider != null && accessToken == null) {
      throw const RemoteRecognitionException(
        'Sign in before submitting a photo.',
      );
    }
    if (accessToken != null) {
      request.headers['Authorization'] = 'Bearer $accessToken';
    }
    final installationId = await installationIdProvider?.call();
    if (installationId != null) {
      request.headers['X-Installation-ID'] = installationId;
    }

    final streamed = await _client.send(request).timeout(
          const Duration(seconds: 120),
          onTimeout: () => throw const RemoteRecognitionException(
            'The recognition service did not respond in time.',
          ),
        );
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode == 401) {
      await onAuthenticationFailure?.call();
      throw const RemoteRecognitionException(
        'Your session expired. Sign in again to continue.',
      );
    }
    if (response.statusCode != 201) {
      throw _recognitionError(response);
    }

    final payload = jsonDecode(response.body) as Map<String, Object?>;
    final match = payload['match']! as Map<String, Object?>;
    final results = (match['results']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(
          (item) => MatchCandidate(
            image: StoredImage.remote(
              id: item['case_id']! as String,
              label: item['subject_label']! as String,
              remoteUrl: item['image_url'] as String?,
            ),
            score: (item['score']! as num).toDouble(),
            structureScore: (item['score']! as num).toDouble(),
            colourScore: (item['score']! as num).toDouble(),
            connectionId: item['connection_id'] as String?,
          ),
        )
        .toList();

    stopwatch.stop();
    return MatchOutcome(
      decision: _decision(match['decision']! as String),
      candidates: results,
      matcherName: name,
      duration: stopwatch.elapsed,
      comparisons: results.length,
    );
  }

  @override
  Future<List<PhotoValidation>> validatePhotos(
    List<MatchPhoto> photos,
  ) async {
    if (photos.isEmpty || photos.length > 5) {
      throw const RemoteRecognitionException(
        'Choose between 1 and 5 photos for this person.',
      );
    }
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/v1/cases/validate'),
    );
    for (final photo in photos) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'images',
          photo.bytes,
          filename: photo.fileName,
        ),
      );
    }
    await _authorize(request);
    final streamed = await _client.send(request).timeout(
          const Duration(seconds: 120),
          onTimeout: () => throw const RemoteRecognitionException(
            'Photo checks did not finish in time.',
          ),
        );
    final response = await http.Response.fromStream(streamed);
    if (response.statusCode == 401) {
      await onAuthenticationFailure?.call();
      throw const RemoteRecognitionException(
        'Your session expired. Sign in again to continue.',
      );
    }
    if (response.statusCode != 200) {
      throw _recognitionError(response);
    }
    final payload = jsonDecode(response.body) as Map<String, Object?>;
    final results =
        (payload['results']! as List<Object?>).cast<Map<String, Object?>>();
    return results
        .map(
          (item) => PhotoValidation(
            photoIndex: (item['photo_index']! as num).toInt(),
            ready: item['ready']! as bool,
            error: item['error'] as String?,
            reasons: ((item['reasons'] as List<Object?>?) ?? const [])
                .map((reason) => reason.toString())
                .toList(),
          ),
        )
        .toList();
  }

  Future<void> _authorize(http.MultipartRequest request) async {
    final accessToken = await tokenProvider?.call();
    if (tokenProvider != null && accessToken == null) {
      throw const RemoteRecognitionException(
        'Sign in before submitting a photo.',
      );
    }
    if (accessToken != null) {
      request.headers['Authorization'] = 'Bearer $accessToken';
    }
    final installationId = await installationIdProvider?.call();
    if (installationId != null) {
      request.headers['X-Installation-ID'] = installationId;
    }
  }

  String _subjectLabel(CaseType caseType) {
    return caseType == CaseType.missing
        ? 'Missing person submission'
        : 'Found person submission';
  }

  Decision _decision(String value) {
    return switch (value) {
      'match' => Decision.match,
      'review' => Decision.review,
      _ => Decision.noMatch,
    };
  }

  RemoteRecognitionException _recognitionError(http.Response response) {
    try {
      final payload = jsonDecode(response.body) as Map<String, Object?>;
      final detail = payload['detail'];
      if (detail is String) {
        return RemoteRecognitionException(detail);
      }
      if (detail is Map<String, Object?>) {
        final error = detail['error']?.toString();
        final reasonValues = detail['reasons'];
        final reasons = reasonValues is List<Object?>
            ? reasonValues.map((reason) => reason.toString()).toList()
            : const <String>[];
        final photoIndex = (detail['photo_index'] as num?)?.toInt();
        if (photoIndex != null && error != null) {
          final message =
              reasons.isEmpty ? error : '$error ${reasons.join(' ')}';
          return RemoteRecognitionException(
            message,
            photoIndex: photoIndex,
            reasons: reasons,
          );
        }
        if (reasons.isNotEmpty) {
          return RemoteRecognitionException(
            reasons.join(', '),
            photoIndex: photoIndex,
            reasons: reasons,
          );
        }
        if (error != null) {
          return RemoteRecognitionException(error);
        }
      }
    } on FormatException {
      return RemoteRecognitionException(
        'Remote recognition failed (${response.statusCode}).',
      );
    }
    return RemoteRecognitionException(
      'Remote recognition failed (${response.statusCode}).',
    );
  }
}

class RemoteRecognitionException implements Exception {
  const RemoteRecognitionException(
    this.message, {
    this.photoIndex,
    this.reasons = const [],
  });

  final String message;
  final int? photoIndex;
  final List<String> reasons;

  @override
  String toString() => message;
}
