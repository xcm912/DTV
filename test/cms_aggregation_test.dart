import 'package:dio/dio.dart';
import 'package:echotv/models/site.dart';
import 'package:echotv/services/cms_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Jason 1.1.88: 几十个采集源只出来几个/搜索进详情卡/起播慢.
// Built-in subscriptions relay every site through one host;
// unlimited concurrency + 3 pages per site throttled the relay.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  CmsService serviceWith(Dio dio) {
    final container = ProviderContainer.test(
      overrides: [
        cmsServiceProvider.overrideWith((ref) => CmsService(ref, dio: dio)),
      ],
    );
    return container.read(cmsServiceProvider);
  }

  test('aggregate concurrency is capped, not one burst per site', () async {
    var inFlight = 0;
    var peak = 0;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            inFlight++;
            if (inFlight > peak) peak = inFlight;
            await Future<void>.delayed(const Duration(milliseconds: 30));
            inFlight--;
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'list': [
                    {
                      'vod_id': 1,
                      'vod_name': '影片',
                      'vod_play_url': '正片\$https://cdn.test/a.m3u8',
                    },
                  ],
                  'pagecount': 1,
                },
              ),
            );
          },
        ),
      );
    final sites = [
      for (var i = 0; i < 48; i++)
        SiteConfig(
          key: 's$i',
          name: '站$i',
          api: 'https://relay.test/?url=https://s$i.test/api',
        ),
    ];
    final results = await serviceWith(
      dio,
    ).searchAllStream(sites, '影片', maxPages: 1).last;
    expect(results.map((v) => v.sourceName).toSet().length, 48);
    expect(peak, lessThanOrEqualTo(16));
  });

  test('transient relay 404 is retried once and rescued', () async {
    var calls = 0;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            calls++;
            if (calls <= 2) {
              // videolist + list fallback both throttled
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response(requestOptions: options, statusCode: 404),
                  type: DioExceptionType.badResponse,
                ),
              );
              return;
            }
            handler.resolve(
              Response(
                requestOptions: options,
                data: {
                  'list': [
                    {
                      'vod_id': 2,
                      'vod_name': '影片',
                      'vod_play_url': '正片\$https://cdn.test/b.m3u8',
                    },
                  ],
                  'pagecount': 1,
                },
              ),
            );
          },
        ),
      );
    final results = await serviceWith(
      dio,
    ).search(SiteConfig(key: 'a', name: '甲', api: 'https://a.test/api'), '影片');
    expect(results.single.id, '2');
    expect(calls, 3);
  });

  test(
    'repeat search reuses cache; detail maxPages=1 fetches no page 2',
    () async {
      final pages = <String?>[];
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              pages.add(options.uri.queryParameters['pg']);
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {
                    'list': [
                      {
                        'vod_id': 3,
                        'vod_name': '影片',
                        'vod_play_url': '正片\$https://cdn.test/c.m3u8',
                      },
                    ],
                    'pagecount': 5,
                  },
                ),
              );
            },
          ),
        );
      final service = serviceWith(dio);
      final site = SiteConfig(key: 'a', name: '甲', api: 'https://a.test/api');
      await service.searchAllStream([site], '影片', maxPages: 1).last;
      expect(pages, ['1']);
      await service.search(site, '影片');
      expect(pages, ['1'], reason: 'second screen must reuse the cached page');
    },
  );
}
