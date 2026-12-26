// the speed camera's words on the device, and which voice says them (/api/camera_voice, top/system/opview_api/camera_voice.py)

/// a sentence the device says
typedef CameraSentence = ({String name, String text});

class CameraVoiceStatus {
  final bool offroad; // it can be changed: not while driving
  final bool spoken; // turned on, and the device's language is Chinese
  final String? voice; // the phone's that's used, by its name, null for TOP's own
  final bool incomplete; // TOP says more than it did as that was sent: its own is used
  final List<String> missing; // sentences TOP has since, for which it says another one of that voice
  final String sample; // to listen to
  final List<CameraSentence> sentences;

  const CameraVoiceStatus(
      {this.offroad = false,
      this.spoken = false,
      this.voice,
      this.incomplete = false,
      this.missing = const [],
      this.sample = '',
      this.sentences = const []});

  factory CameraVoiceStatus.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    final voice = j['voice'], sentences = j['sentences'], missing = j['missing'];
    return CameraVoiceStatus(
      offroad: j['offroad'] == true,
      spoken: j['spoken'] == true,
      voice: voice is String ? voice : null,
      incomplete: j['incomplete'] == true,
      missing: missing is List ? missing.whereType<String>().toList() : const [],
      sample: '${j['sample'] ?? ''}',
      sentences: [
        for (final s in sentences is List ? sentences.whereType<Map>() : const <Map>[]) (name: '${s['name']}', text: '${s['text']}'),
      ],
    );
  }
}
