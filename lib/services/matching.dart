import '../models/models.dart';
import 'geo.dart';

const double weightEta = 0.4;
const double weightSpecialty = 0.3;
const double weightBeds = 0.3;

/// ETAs at or beyond this many minutes score zero.
const double etaCutoffMinutes = 45;

/// This many free beds (or more) score the full bed score.
const int bedsForFullScore = 8;

/// Scores every hospital for the request and returns them best first.
///
/// Hospitals that have the specialty and a free bed always rank above ones
/// that do not, then everything is ordered by the weighted score.
List<HospitalMatch> rankHospitals(List<Hospital> hospitals, EmergencyRequest request) {
  final matches = hospitals.map((h) => scoreHospital(h, request)).toList();
  matches.sort((a, b) {
    if (a.suitable != b.suitable) return a.suitable ? -1 : 1;
    return b.score.compareTo(a.score);
  });
  return matches;
}

HospitalMatch scoreHospital(Hospital h, EmergencyRequest request) {
  final distance = meters(request.location, h.location);
  final eta = etaSeconds(request.location, h.location);
  final etaScore = (1 - (eta / 60) / etaCutoffMinutes).clamp(0.0, 1.0);
  final specialtyScore = h.supports(request.condition) ? 1.0 : 0.0;
  final bedScore = h.freeBeds <= 0 ? 0.0 : (h.freeBeds / bedsForFullScore).clamp(0.0, 1.0);
  final score = weightEta * etaScore + weightSpecialty * specialtyScore + weightBeds * bedScore;
  return HospitalMatch(
    hospital: h,
    distanceKm: distance / 1000,
    etaSeconds: eta,
    etaScore: etaScore,
    specialtyScore: specialtyScore,
    bedScore: bedScore,
    score: score,
    suitable: specialtyScore > 0 && h.freeBeds > 0,
  );
}
