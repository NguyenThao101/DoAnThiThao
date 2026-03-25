// simple event bus for cross-page notifications
import 'dart:async';

final StreamController<String> _eventController = StreamController<String>.broadcast();

Stream<String> get eventStream => _eventController.stream;

void emitEvent(String event) {
  try {
    _eventController.add(event);
  } catch (_) {}
}

