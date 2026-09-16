/// Voice for a clerking session.
///
/// LiveKit carries the audio both ways: the phone publishes the microphone, the
/// worker subscribes, runs the engine, and publishes the patient's reply back
/// as speech. Nothing about the clerking itself happens here — this class knows
/// how to open and close an audio channel and nothing about cases, marks or
/// phases.
///
/// THE TRANSCRIPT DOES NOT COME FROM LIVEKIT. It comes from Postgres Changes on
/// `clinical_case_turns`, because that table IS the transcript the mark is
/// computed from. Rendering LiveKit's transcription events instead would give
/// two sources that can disagree, and the one on screen would be the one not
/// being marked.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:permission_handler/permission_handler.dart';

enum VoiceState {
  idle,

  /// Asking for the mic, fetching a token, joining the room.
  connecting,

  /// Connected, mic live, the worker is listening.
  live,

  /// The student denied the microphone. Recoverable, and not an error.
  micDenied,

  failed,
}

class CaseVoice {
  Room? _room;
  EventsListener<RoomEvent>? _events;

  final _state = ValueNotifier<VoiceState>(VoiceState.idle);
  ValueListenable<VoiceState> get state => _state;

  /// True while the worker is speaking, so the UI can stop inviting the student
  /// to talk over the patient.
  final _agentSpeaking = ValueNotifier<bool>(false);
  ValueListenable<bool> get agentSpeaking => _agentSpeaking;

  String? _error;
  String? get error => _error;

  bool get isLive => _state.value == VoiceState.live;

  /// Join the room minted for this session.
  ///
  /// [url] and [token] come from `/voice/token/{sessionId}` — the app never
  /// holds a LiveKit secret, and the token is scoped to one room and expires.
  Future<void> connect({required String url, required String token}) async {
    if (_state.value == VoiceState.connecting || isLive) return;
    _state.value = VoiceState.connecting;
    _error = null;

    // Asked before connecting rather than after: joining a room we cannot speak
    // into leaves the student staring at a live session that ignores them.
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) {
      _state.value = VoiceState.micDenied;
      return;
    }

    try {
      final room = Room(
        roomOptions: const RoomOptions(
          adaptiveStream: true,
          dynacast: true,
          // The patient's voice is the whole point; never let it be dropped for
          // bandwidth the way a video track would be.
          defaultAudioPublishOptions: AudioPublishOptions(dtx: true),
        ),
      );
      _room = room;

      _events = room.createListener()
        ..on<RoomDisconnectedEvent>((_) {
          _agentSpeaking.value = false;
          if (_state.value != VoiceState.idle) _state.value = VoiceState.idle;
        })
        ..on<ActiveSpeakersChangedEvent>((e) {
          // Anyone speaking who is not us is the patient.
          _agentSpeaking.value = e.speakers.any((s) => s is! LocalParticipant);
        });

      await room.connect(url, token);
      await room.localParticipant?.setMicrophoneEnabled(true);
      _state.value = VoiceState.live;
    } catch (e) {
      _error = e.toString();
      _state.value = VoiceState.failed;
      await _teardown();
    }
  }

  /// Stop publishing without leaving the room — for a student who wants to
  /// think before answering.
  Future<void> setMuted(bool muted) async {
    await _room?.localParticipant?.setMicrophoneEnabled(!muted);
  }

  Future<void> disconnect() async {
    _state.value = VoiceState.idle;
    await _teardown();
  }

  Future<void> _teardown() async {
    await _events?.dispose();
    _events = null;
    await _room?.disconnect();
    await _room?.dispose();
    _room = null;
    _agentSpeaking.value = false;
  }

  void dispose() {
    // Fire and forget: a disposing widget cannot await, and leaving the room
    // open would keep the worker in it and keep billing for audio.
    unawaited(_teardown());
    _state.dispose();
    _agentSpeaking.dispose();
  }
}
