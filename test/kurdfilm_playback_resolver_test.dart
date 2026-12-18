import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:live_wave/providers/kurdfilm/kurdfilm_playback_resolver.dart';
import 'package:live_wave/providers/kurdfilm/kurdfilm_provider.dart';
import 'package:live_wave/providers/kurdfilm/models/kurdfilm_playback_result.dart';

void main() {
  group('KurdFilmPlaybackResolver', () {
    test('resolves movie HLS via detail + player API with required headers', () async {
      final seen = <String>[];
      final client = MockClient((request) async {
        seen.add('${request.method} ${request.url}');
        expect(request.headers['User-Agent'], isNotEmpty);
        expect(request.headers['Referer'], isNotEmpty);

        if (request.url.path.endsWith('/movies/21465827194')) {
          expect(request.headers['Referer'], contains('kurdfilm.krd'));
          return http.Response(
            jsonEncode({
              'data': {
                'id': 21465827194,
                'tmdb_id': 573791,
                'title': 'The Battle: Roar to Victory',
                'embed_url':
                    'https://kurdfilm.krd/play-kf-proxy?url=https%3A%2F%2F2plus2isequalto1.by%2Fembed%2Fmovie%2F573791%3Fvtt%3Dhttps%253A%252F%252Fapp.kurdfilm.krd%252Fstorage%252Fsubtitles%252Fx.vtt%26vttlabel%3DKurdish',
                'servers': [
                  {
                    'name': 'کوردفیلم',
                    'url':
                        'https://kurdfilm.krd/play-kf-proxy?url=https%3A%2F%2F2plus2isequalto1.by%2Fembed%2Fmovie%2F573791%3Fvtt%3Dhttps%253A%252F%252Fapp.kurdfilm.krd%252Fstorage%252Fsubtitles%252Fx.vtt%26vttlabel%3DKurdish',
                  }
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (request.url.path == '/player/movie/573791') {
          expect(request.headers['Accept'], 'application/json');
          expect(request.url.queryParameters['vttlabel'], 'Kurdish');
          expect(request.url.queryParameters.containsKey('source'), isFalse);
          return http.Response(
            jsonEncode({
              'expiresAt':
                  DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
              'sources': [
                {
                  'provider': {'id': 'self', 'name': 'Self'},
                  'type': 'hls',
                  'url':
                      'https://self-encrypt.2plus2isequalto1.by/movie/573791/index.m3u8',
                },
                {
                  'provider': {'id': 'vixsrc', 'name': 'Vixsrc'},
                  'type': 'hls',
                  'url':
                      'https://2plus2isequalto1.by/v1/proxy?data=abc',
                },
              ],
              'subtitles': [
                {
                  'label': 'Kurdish',
                  'self': true,
                  'url':
                      'https://self-encrypt.2plus2isequalto1.by/sub/x.vtt',
                },
                {
                  'label': 'en-English 1',
                  'url':
                      'https://2plus2isequalto1.by/v1/proxy?data=sub',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('not found', 404);
      });

      final resolver = KurdFilmPlaybackResolver(client: client);
      final result = await resolver.resolveMovie(kurdFilmId: '21465827194');

      expect(result.streamUrl, contains('/v1/proxy'));
      expect(result.streamType, 'hls');
      expect(result.providerId, 'vixsrc');
      expect(result.subtitleUrl, contains('/v1/proxy?data=sub'));
      expect(result.headers['User-Agent'], KurdFilmProvider.userAgent);
      expect(result.headers['Referer'], contains('2plus2isequalto1.by'));
      expect(result.isExpired, isFalse);
      expect(seen.any((s) => s.contains('/movies/21465827194')), isTrue);
      expect(seen.any((s) => s.contains('/player/movie/573791')), isTrue);
    });

    test('resolves episode playback without forcing source=self', () async {
      final client = MockClient((request) async {
        if (request.url.path.endsWith('/tvshows/2146540014')) {
          return http.Response(
            jsonEncode({
              'data': {
                'id': 2146540014,
                'tmdb_id': '279246',
                'seasons': [
                  {
                    'number': 1,
                    'episodes': [
                      {
                        'number': 1,
                        'embed_url':
                            'https://kurdfilm.krd/play-kf-proxy?url=https%3A%2F%2F2plus2isequalto1.by%2Fembed%2Ftv%2F279246%2F1%2F1%3Fvtt%3Dvtt1%26vttlabel%3DKurdish%26source%3Dself',
                        'servers': [
                          {
                            'name': 'کوردفیلم',
                            'url':
                                'https://kurdfilm.krd/play-kf-proxy?url=https%3A%2F%2F2plus2isequalto1.by%2Fembed%2Ftv%2F279246%2F1%2F1%3Fsource%3Dself',
                          }
                        ],
                      }
                    ],
                  }
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (request.url.path == '/player/tv/279246/1/1') {
          expect(request.url.queryParameters['source'], isNull);
          return http.Response(
            jsonEncode({
              'expiresAt':
                  DateTime.now().toUtc().add(const Duration(minutes: 30)).toIso8601String(),
              'sources': [
                {
                  'provider': {'id': 'kisskh', 'name': 'Kisskh'},
                  'type': 'hls',
                  'url': 'https://2plus2isequalto1.by/v1/proxy?data=ep1',
                }
              ],
              'subtitles': [],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('missing', 404);
      });

      final resolver = KurdFilmPlaybackResolver(client: client);
      final result = await resolver.resolveEpisode(
        kurdFilmId: '2146540014',
        season: 1,
        episode: 1,
      );

      expect(result.streamUrl, contains('data=ep1'));
      expect(result.headers['Accept'], '*/*');
    });

    test('resolves by tmdbId alone when kurdFilmId is absent', () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/player/movie/155');
        return http.Response(
          jsonEncode({
            'expiresAt':
                DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
            'sources': [
              {
                'type': 'hls',
                'url': 'https://2plus2isequalto1.by/v1/proxy?data=batman',
                'provider': {'id': 'vixsrc'},
              }
            ],
            'subtitles': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final resolver = KurdFilmPlaybackResolver(client: client);
      final result = await resolver.resolveMovie(tmdbId: 155);
      expect(result.streamUrl, contains('batman'));
    });

    test('throws authRequired on 401 detail', () async {
      final client = MockClient((request) async {
        return http.Response('unauthorized', 401);
      });
      final resolver = KurdFilmPlaybackResolver(client: client);
      expect(
        () => resolver.resolveMovie(kurdFilmId: '1', tmdbId: null),
        throwsA(
          isA<KurdFilmPlaybackException>().having(
            (e) => e.code,
            'code',
            KurdFilmPlaybackErrorCode.authRequired,
          ),
        ),
      );
    });

    test('throws noStream when only self-encrypt sources exist', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'expiresAt':
                DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
            'sources': [
              {
                'type': 'hls',
                'url':
                    'https://self-encrypt.2plus2isequalto1.by/tv/1/1/1/index.m3u8',
              }
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final resolver = KurdFilmPlaybackResolver(client: client);
      expect(
        () => resolver.resolveMovie(tmdbId: 1),
        throwsA(
          isA<KurdFilmPlaybackException>().having(
            (e) => e.code,
            'code',
            KurdFilmPlaybackErrorCode.unsupported,
          ),
        ),
      );
    });

    test('throws expired when expiresAt is in the past', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'expiresAt':
                DateTime.now().toUtc().subtract(const Duration(minutes: 1)).toIso8601String(),
            'sources': [
              {
                'type': 'hls',
                'url': 'https://2plus2isequalto1.by/v1/proxy?data=old',
              }
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final resolver = KurdFilmPlaybackResolver(client: client);
      expect(
        () => resolver.resolveMovie(tmdbId: 1),
        throwsA(
          isA<KurdFilmPlaybackException>().having(
            (e) => e.code,
            'code',
            KurdFilmPlaybackErrorCode.expired,
          ),
        ),
      );
    });

    test('throws noStream when player returns empty sources', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({'expiresAt': null, 'sources': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final resolver = KurdFilmPlaybackResolver(client: client);
      expect(
        () => resolver.resolveMovie(tmdbId: 1),
        throwsA(
          isA<KurdFilmPlaybackException>().having(
            (e) => e.code,
            'code',
            KurdFilmPlaybackErrorCode.noStream,
          ),
        ),
      );
    });

    test('playbackHeadersFor sets Referer/Origin from stream host', () {
      final headers = KurdFilmPlaybackResolver.playbackHeadersFor(
        'https://2plus2isequalto1.by/v1/proxy?data=x',
      );
      expect(headers['Referer'], 'https://2plus2isequalto1.by/');
      expect(headers['Origin'], 'https://2plus2isequalto1.by');
      expect(headers['User-Agent'], KurdFilmProvider.userAgent);
    });

    test('resolveFresh re-queries instead of reusing expired URL', () async {
      var playerHits = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/player/movie/10') {
          playerHits++;
          return http.Response(
            jsonEncode({
              'expiresAt':
                  DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
              'sources': [
                {
                  'type': 'hls',
                  'url': 'https://2plus2isequalto1.by/v1/proxy?data=hit$playerHits',
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('no', 404);
      });

      final resolver = KurdFilmPlaybackResolver(client: client);
      final first = await resolver.resolveMovie(tmdbId: 10);
      final second = await resolver.resolveFresh(
        first,
        tmdbId: 10,
        isMovie: true,
      );
      expect(playerHits, 2);
      expect(second.streamUrl, isNot(equals(first.streamUrl)));
    });

    test('links self-encrypt subtitles and keeps proxied tracks', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/player/movie/11') {
          return http.Response(
            jsonEncode({
              'expiresAt':
                  DateTime.now().toUtc().add(const Duration(hours: 1)).toIso8601String(),
              'sources': [
                {
                  'type': 'hls',
                  'url': 'https://2plus2isequalto1.by/v1/proxy?data=movie',
                }
              ],
              'subtitles': [
                {
                  'label': 'Kurdish',
                  'self': true,
                  'url': 'https://self-encrypt.2plus2isequalto1.by/sub/subtitle_a.vtt',
                },
                {
                  'label': 'English',
                  'url': 'https://2plus2isequalto1.by/v1/proxy?data=en',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'POST' && request.url.path == '/_open') {
          expect(request.headers['Origin'], 'https://2plus2isequalto1.by');
          expect(jsonDecode(request.body)['s'], '/sub/subtitle_a.vtt');
          return http.Response(jsonEncode({'s': 'token-1'}), 200);
        }
        return http.Response('no', 404);
      });

      final result = await KurdFilmPlaybackResolver(client: client).resolveMovie(tmdbId: 11);
      expect(result.subtitles, hasLength(2));
      expect(result.subtitles.first.label, 'Kurdish');
      expect(result.subtitles.first.url, contains('/_k/token-1/sub/subtitle_a.vtt'));
      expect(result.subtitles.last.url, contains('/v1/proxy?data=en'));
      expect(result.subtitleUrl, contains('/_k/token-1/'));
    });

    test('plays when the subtitle link fails', () async {
      final client = MockClient((request) async {
        if (request.url.path == '/player/movie/12') {
          return http.Response(
            jsonEncode({
              'sources': [
                {
                  'type': 'hls',
                  'url': 'https://2plus2isequalto1.by/v1/proxy?data=nosub',
                }
              ],
              'subtitles': [
                {
                  'label': 'Kurdish',
                  'self': true,
                  'url': 'https://self-encrypt.2plus2isequalto1.by/sub/missing.vtt',
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('no', 404);
      });

      final result = await KurdFilmPlaybackResolver(client: client).resolveMovie(tmdbId: 12);
      expect(result.streamUrl, contains('nosub'));
      expect(result.subtitles, isEmpty);
      expect(result.subtitleUrl, isNull);
    });
  });
}
