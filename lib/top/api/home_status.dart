// the car and whether openpilot runs, for the first page (/api/home, top/system/opview_api/home.py)

class HomeStatus {
  final bool offroad; // openpilot isn't running: the car is off, or offroadMode
  final bool offroadMode; // kept off with the car on, until the device restarts
  final String carModel; // the picked one, '' for the one that was found
  final String car; // the last one that was found, '' before that

  const HomeStatus({required this.offroad, this.offroadMode = false, this.carModel = '', this.car = ''});

  factory HomeStatus.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    String text(String key) => j[key] is String ? j[key] as String : '';
    return HomeStatus(
      offroad: j['offroad'] == true, // not said: not known to be parked
      offroadMode: j['offroad_mode'] == true,
      carModel: text('car_model'),
      car: text('car'),
    );
  }
}

/// "C3X", '' for one that doesn't say
String deviceModel(String deviceType) => switch (deviceType) { 'tici' => 'C3', 'tizi' => 'C3X', 'mici' => 'C4', _ => '' };

/// the first of CarModel's options: the car is found by itself
const carNotPicked = '[-Not selected-]';

// written in capitals, unlike the other words of a model's name
const _capitals = {
  'ADX', 'ATS', 'AWD', 'BMW', 'BYD', 'CHR', 'CRV', 'CT', 'CTH', 'CX', 'ES', 'ESV', 'EU', 'EUV', 'EV', 'FL', 'GM', 'GMC', 'GS', 'GT', 'GX', 'HD', //
  'HEV', 'HRV', 'IC', 'ID', 'ILX', 'IS', 'LC', 'LF', 'LS', 'LX', 'MDX', 'MG', 'MMR', 'NBOX', 'NMS', 'NX', 'PHEV', 'PSA', 'RAM', 'RC', 'RDX', 'RX', //
  'SDSU', 'SUV', 'TLX', 'TROC', 'TSS', 'TSSP', 'TWN', 'UX',
};

/// "TOYOTA_PRIUS_V" -> "Toyota Prius v": as openpilot names cars, and as they're called
String carTitle(String model) {
  String word(String w) {
    if (RegExp(r'^\d+(ST|ND|RD|TH)$').hasMatch(w)) return w.toLowerCase();
    final asItIs = w.length == 1 || _capitals.contains(w) || w.contains(RegExp(r'\d')) || w != w.toUpperCase();
    return asItIs ? w : w[0] + w.substring(1).toLowerCase();
  }

  return model.split(RegExp(r'[_\s]+')).where((w) => w.isNotEmpty).map(word).join(' ').replaceFirst('Prius V', 'Prius v');
}
