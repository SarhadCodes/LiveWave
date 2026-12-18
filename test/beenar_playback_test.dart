import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:live_wave/providers/beenar/beenar_playback_resolver.dart';

void main() {
  test('plays Vidmoly HLS and Sendvid MP4 and skips iframe-only hosts', () async {
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/client/title-show/3066') {
        return http.Response(
          jsonEncode({
            'data': {
              'videos': [
                {
                  'id': 1,
                  'category': 'full',
                  'url': 'https://vidmoly.org/embed/1',
                  'quality': '1080p',
                  'server_id': 6,
                  'server': {'name': 'Vidmoly'},
                },
                {
                  'id': 2,
                  'category': 'full',
                  'url': 'https://sendvid.com/embed/2',
                  'quality': '720p',
                  'server_id': 8,
                  'server': {'name': 'Sendvid'},
                },
                {
                  'id': 3,
                  'category': 'full',
                  'url': 'https://turboembed.com/watch/3',
                  'quality': '1080p',
                  'server_id': 18,
                  'server': {'name': 'Beenar'},
                },
                {
                  'id': 4,
                  'category': 'trailer',
                  'url': 'https://youtu.be/abc',
                  'quality': '1080p',
                  'server_id': 16,
                  'server': {'name': 'Trailer'},
                },
                {
                  'id': 5,
                  'category': 'download',
                  'url': 'https://drive.google.com/file/d/x/view',
                  'quality': '1080p',
                  'server_id': 13,
                  'server': {'name': 'Download'},
                },
              ],
            },
          }),
          200,
        );
      }
      if (request.url.host == 'vidmoly.org') {
        return http.Response('<html><script>file:"https://cdn.example/play.m3u8"</script></html>', 200);
      }
      if (request.url.host == 'sendvid.com') {
        return http.Response('<video src="https://videos.example/a.mp4"></video>', 200);
      }
      if (request.url.host == 'turboembed.com') {
        return http.Response('<html><title>Loading</title></html>', 200);
      }
      if (path.endsWith('.m3u8')) {
        return http.Response('#EXTM3U\n#EXTINF:1,\nhttps://cdn.example/a.ts\n', 200, headers: {
          'content-type': 'application/vnd.apple.mpegurl',
        });
      }
      if (path.endsWith('.mp4')) {
        return http.Response('ftyp', 200, headers: {'content-type': 'video/mp4'});
      }
      return http.Response('no', 404);
    });

    final options = await BeenarPlaybackResolver(client: client).resolveMovie('3066');
    expect(options.playable.map((source) => source.label), ['Vidmoly', 'Sendvid']);
    expect(options.playable.first.streamUrl, 'https://cdn.example/play.m3u8');
    expect(options.playable.first.headers['Referer'], 'https://vidmoly.org/embed/1');
    expect(options.playable.last.streamUrl, 'https://videos.example/a.mp4');
    expect(options.externalPages, ['https://turboembed.com/watch/3']);
  });

  test('loads a later season episode from series-season', () async {
    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add(request.url.path);
      if (request.url.path == '/api/client/series-show/1638') {
        return http.Response(
          jsonEncode({
            'data': {
              'seasons': [
                {'id': 667, 'number': 2},
              ],
            },
          }),
          200,
        );
      }
      if (request.url.path == '/api/client/series-season/667') {
        return http.Response(
          jsonEncode({
            'episodes': [
              {
                'episode_number': 1,
                'videos': [
                  {
                    'id': 9,
                    'category': 'full',
                    'url': 'https://vidmoly.org/embed/s2',
                    'quality': '1080p',
                    'server_id': 6,
                    'server': {'name': 'Vidmoly'},
                  },
                ],
              },
            ],
          }),
          200,
        );
      }
      if (request.url.host == 'vidmoly.org') {
        return http.Response('<html><script>file:"https://cdn.example/s2.m3u8"</script></html>', 200);
      }
      if (request.url.path.endsWith('.m3u8')) {
        return http.Response('#EXTM3U\n#EXTINF:1,\nhttps://cdn.example/a.ts\n', 200, headers: {
          'content-type': 'application/vnd.apple.mpegurl',
        });
      }
      return http.Response('no', 404);
    });

    final options = await BeenarPlaybackResolver(client: client).resolveEpisode(
      '1638',
      season: 2,
      episode: 1,
    );
    expect(requested, contains('/api/client/series-season/667'));
    expect(options.playable.single.streamUrl, 'https://cdn.example/s2.m3u8');
  });
}
