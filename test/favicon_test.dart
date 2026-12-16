import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'package:lain_scrape_api/shared/favicon.dart';

void main() {
  test('the icon is revalidated by content instead of a day-long cache', () {
    final url = Uri.parse('http://localhost/favicon.svg');
    final first = faviconResponse(Request('GET', url), '<svg/>');
    expect(first.statusCode, 200);
    expect(first.headers['cache-control'], 'no-cache');
    final tag = first.headers['etag'];
    expect(tag, isNotNull);

    final unchanged = faviconResponse(
      Request('GET', url, headers: {'if-none-match': tag!}),
      '<svg/>',
    );
    expect(unchanged.statusCode, 304);

    final changed = faviconResponse(
      Request('GET', url, headers: {'if-none-match': tag}),
      '<svg viewBox="0 0 1 1"/>',
    );
    expect(changed.statusCode, 200);
    expect(changed.headers['etag'], isNot(tag));
  });
}
