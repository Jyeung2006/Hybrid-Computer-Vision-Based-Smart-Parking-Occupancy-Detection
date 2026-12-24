import 'dart:js_interop';
import 'package:web/web.dart' as web;

void Function() listenFullscreen(void Function(bool) listener) {
  final callback = ((web.Event event) => listener(
    web.document.fullscreenElement != null,
  )).toJS;
  web.document.addEventListener('fullscreenchange', callback);
  return () => web.document.removeEventListener('fullscreenchange', callback);
}

Future<void> toggleFullscreen() async {
  if (web.document.fullscreenElement == null) {
    await web.document.documentElement!.requestFullscreen().toDart;
  } else {
    await web.document.exitFullscreen().toDart;
  }
}
