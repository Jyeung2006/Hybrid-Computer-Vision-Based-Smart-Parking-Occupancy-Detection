import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

abstract class ReviewPlayer extends ChangeNotifier {
  bool get ready;
  bool get playing;
  String? get error;
  Duration get position;
  Duration get duration;
  Future<void> initialize();
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> speed(double speed);
  Widget video();
}

class BrowserReviewPlayer extends ReviewPlayer {
  BrowserReviewPlayer(Uri uri)
    : controller = VideoPlayerController.networkUrl(uri) {
    controller.addListener(notifyListeners);
  }
  final VideoPlayerController controller;
  @override
  bool get ready => controller.value.isInitialized;
  @override
  bool get playing => controller.value.isPlaying;
  @override
  String? get error => controller.value.errorDescription;
  @override
  Duration get position => controller.value.position;
  @override
  Duration get duration => controller.value.duration;
  @override
  Future<void> initialize() async {
    await controller.initialize();
    await controller.setVolume(0);
  }

  @override
  Future<void> play() => controller.play();
  @override
  Future<void> pause() => controller.pause();
  @override
  Future<void> seek(Duration position) => controller.seekTo(position);
  @override
  Future<void> speed(double speed) => controller.setPlaybackSpeed(speed);
  @override
  Widget video() => VideoPlayer(controller);
  @override
  void dispose() {
    controller.removeListener(notifyListeners);
    controller.dispose();
    super.dispose();
  }
}
