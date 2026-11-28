import 'dart:js_interop';

import 'package:web/web.dart' as web;

Future<T> withRefreshLock<T>(String group, Future<T> Function() action) async {
  late T result;
  await web.window.navigator.locks
      .request(
        'achuppori-refresh-$group',
        ((JSAny? lock) => action().then((value) {
          result = value;
        }).toJS).toJS,
      )
      .toDart;
  return result;
}
