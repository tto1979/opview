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

/// how a car is drawn (car_picture.dart)
enum CarBody { sedan, hatchback, wagon, suv, pickup, van }

// by a word of its name. The first that's there, so "Santa Cruz" before "Santa Fe", and "Corolla Cross" before a Corolla
const _bodies = <(CarBody, String)>[
  (CarBody.pickup, r'RAM|F_?150|F_?350|SILVERADO|SIERRA|RIDGELINE|MAVERICK|TACOMA|TUNDRA|HILUX|RANGER|SANTA_CRUZ|CYBERTRUCK|R1T|FRONTIER|AMAROK'),
  (CarBody.van, r'SIENNA|ALPHARD|VELLFIRE|ODYSSEY|STARIA|CARNIVAL|SEDONA|CARAVAN|PACIFICA|TRANSPORTER|CADDY|CRAFTER|MULTIVAN|SHARAN|TOURAN|CUSTIN|TOWNACE|FREED'),
  (CarBody.wagon, r'PRIUS_V|PRIUS_PLUS|ALLTRACK|LEVORG|OUTBACK|SPORTSVAN|WAGON|MG_5|TOURING_SPORTS|VARIANT|ESTATE'),
  (
    CarBody.suv,
    r'CROSS|RAV4H?|HIGHLANDER|CHR|C_HR|VENZA|BZ4X|SEQUOIA|4RUNNER|LAND_CRUISER|FORTUNER|HARRIER|KLUGER|LEXUS_(NX|RX|UX|LX|GX|TX|LBX|RZ)|CR_?V|HR_?V|PILOT|PASSPORT|PROLOGUE'
        r'|MDX|RDX|TUCSON|SANTA_FE|PALISADE|KONA|VENUE|CRETA|BAYON|IONIQ_5|SPORTAGE|SORENTO|TELLURIDE|SELTOS|NIRO|EV6|EV9|GV\d\d|FORESTER|CROSSTREK|XV|ASCENT|SOLTERRA'
        r'|TIGUAN|ATLAS|TAOS|T_?ROC|T_?CROSS|TERAMONT|TOUAREG|KODIAQ|KAROQ|KAMIQ|ATECA|FORMENTOR|Q\d|CX_?\d|ROGUE|X_?TRAIL|QASHQAI|KICKS|ARIYA|ESCALADE|EQUINOX|SUBURBAN'
        r'|TAHOE|YUKON|TRAILBLAZER|TRAVERSE|ACADIA|BLAZER|TRAX|EXPLORER|ESCAPE|KUGA|BRONCO|EDGE|EXPEDITION|MACH_E|JEEP|CHEROKEE|MODEL_[YX]|R1S?|XT\d|MACAN|CAYENNE|NEXO|ATTO|ADX|ID_?[4-6]|DURANGO|HRV',
  ),
  (CarBody.hatchback, r'PRIUS|HATCH|YARIS|AURIS|GOLF|POLO|FABIA|SCALA|LEAF|FIT|JAZZ|BOLT|VOLT|IONIQ(?!_6)|CEED|I[123]0|ID_?3|LEXUS_CTH?|HONDA_E|NBOX|BORN|VELOSTER|IMPREZA|PEUGEOT_208|A3|CIVIC_HB|SPARK|MICRA|NOTE|MAZDA_?2|FOCUS|LEON'),
];

final _bodyWords = [for (final (body, words) in _bodies) (body, RegExp('(?<![A-Z0-9])($words)(?![A-Z])'))];

/// what kind of car [model] is, by its name. A sedan when that doesn't say
CarBody bodyOf(String model) {
  final name = model.toUpperCase().replaceAll(RegExp(r'[\s-]+'), '_');
  for (final (body, words) in _bodyWords) {
    if (words.hasMatch(name)) return body;
  }
  return CarBody.sedan;
}
