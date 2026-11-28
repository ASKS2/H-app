//! Hospital scoring and ranking. Mirrors `lib/services/matching.dart`.

use crate::geo::{eta_seconds, meters, LatLng};
use crate::models::{Condition, Hospital, HospitalMatch};

pub const WEIGHT_ETA: f64 = 0.4;
pub const WEIGHT_SPECIALTY: f64 = 0.3;
pub const WEIGHT_BEDS: f64 = 0.3;
/// ETAs at or beyond this many minutes score zero.
pub const ETA_CUTOFF_MINUTES: f64 = 45.0;
/// This many free beds (or more) score the full bed score.
pub const BEDS_FOR_FULL_SCORE: f64 = 8.0;

pub fn score_hospital(h: &Hospital, condition: Condition, patient: LatLng) -> HospitalMatch {
    let distance = meters(patient, h.loc());
    let eta = eta_seconds(patient, h.loc());
    let eta_score = (1.0 - (eta / 60.0) / ETA_CUTOFF_MINUTES).clamp(0.0, 1.0);
    let specialty_score = if h.supports(condition) { 1.0 } else { 0.0 };
    let bed_score = if h.free_beds <= 0 {
        0.0
    } else {
        (h.free_beds as f64 / BEDS_FOR_FULL_SCORE).clamp(0.0, 1.0)
    };
    let score =
        WEIGHT_ETA * eta_score + WEIGHT_SPECIALTY * specialty_score + WEIGHT_BEDS * bed_score;
    HospitalMatch {
        hospital_id: h.id.clone(),
        distance_km: distance / 1000.0,
        eta_seconds: eta,
        eta_score,
        specialty_score,
        bed_score,
        score,
        suitable: specialty_score > 0.0 && h.free_beds > 0,
    }
}

/// Scores every hospital and returns them best first.
///
/// Hospitals that have the specialty and a free bed always rank above ones that
/// do not; within each group the order is by weighted score, descending.
pub fn rank_hospitals(
    hospitals: &[Hospital],
    condition: Condition,
    patient: LatLng,
) -> Vec<HospitalMatch> {
    let mut matches: Vec<HospitalMatch> = hospitals
        .iter()
        .map(|h| score_hospital(h, condition, patient))
        .collect();
    matches.sort_by(|a, b| {
        b.suitable
            .cmp(&a.suitable)
            .then(b.score.total_cmp(&a.score))
    });
    matches
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::geo::DEMO_PATIENT;
    use crate::seed::seed_hospitals;
    use rand::rngs::StdRng;
    use rand::SeedableRng;

    fn hospitals() -> Vec<Hospital> {
        seed_hospitals(&mut StdRng::seed_from_u64(1))
    }

    #[test]
    fn weights_add_up_to_one() {
        assert!((WEIGHT_ETA + WEIGHT_SPECIALTY + WEIGHT_BEDS - 1.0).abs() < 1e-9);
    }

    #[test]
    fn every_score_stays_between_0_and_1() {
        let hs = hospitals();
        for &c in Condition::ALL {
            for m in rank_hospitals(&hs, c, DEMO_PATIENT) {
                assert!((0.0..=1.0).contains(&m.score), "{m:?}");
            }
        }
    }

    #[test]
    fn hospitals_without_the_specialty_rank_below_suitable_ones() {
        let hs = hospitals();
        let ranked = rank_hospitals(&hs, Condition::Burns, DEMO_PATIENT);
        let first_unsuitable = ranked.iter().position(|m| !m.suitable).unwrap();
        assert!(first_unsuitable > 0);
        assert!(ranked[first_unsuitable..].iter().all(|m| !m.suitable));
        // Fortis Escorts is a heart institute with no burns unit.
        let escorts = ranked.iter().find(|m| m.hospital_id == "escorts").unwrap();
        assert!(!escorts.suitable);
        assert_eq!(escorts.specialty_score, 0.0);
    }

    #[test]
    fn a_full_hospital_is_unsuitable_and_scores_zero_for_beds() {
        let mut hs = hospitals();
        let best = rank_hospitals(&hs, Condition::Cardiac, DEMO_PATIENT)[0]
            .hospital_id
            .clone();
        hs.iter_mut().find(|h| h.id == best).unwrap().free_beds = 0;
        let after = rank_hospitals(&hs, Condition::Cardiac, DEMO_PATIENT);
        assert_ne!(after[0].hospital_id, best);
        let full = after.iter().find(|m| m.hospital_id == best).unwrap();
        assert!(!full.suitable);
        assert_eq!(full.bed_score, 0.0);
    }

    #[test]
    fn closer_hospitals_score_higher_on_eta() {
        let hs = hospitals();
        let ranked = rank_hospitals(&hs, Condition::Other, DEMO_PATIENT);
        let nearest = ranked
            .iter()
            .min_by(|a, b| a.eta_seconds.total_cmp(&b.eta_seconds))
            .unwrap();
        let farthest = ranked
            .iter()
            .max_by(|a, b| a.eta_seconds.total_cmp(&b.eta_seconds))
            .unwrap();
        assert!(nearest.eta_score > farthest.eta_score);
    }

    #[test]
    fn more_free_beds_raise_the_bed_score_until_the_cap() {
        let mut hs = hospitals();
        let h = &mut hs[0];
        let mut score_with = |beds: i64| {
            h.free_beds = beds;
            score_hospital(h, Condition::Cardiac, DEMO_PATIENT).bed_score
        };
        let low = score_with(2);
        let mid = score_with(6);
        let high = score_with(30);
        assert!(mid > low);
        assert_eq!(high, 1.0);
        assert_eq!(low, 0.25);
    }

    #[test]
    fn other_matches_every_hospital_on_specialty() {
        for m in rank_hospitals(&hospitals(), Condition::Other, DEMO_PATIENT) {
            assert_eq!(m.specialty_score, 1.0);
        }
    }

    #[test]
    fn score_is_the_weighted_sum_worked_by_hand() {
        let mut hs = hospitals();
        let h = hs.iter_mut().find(|h| h.id == "aiims").unwrap();
        h.free_beds = 4;
        let m = score_hospital(h, Condition::Cardiac, DEMO_PATIENT);
        // eta ~ 7.2 km * 1.4 / 8.333 m/s ~ 1210 s ~ 20.2 min -> 1 - 20.2/45 ~ 0.551
        assert!((m.eta_seconds - 1210.0).abs() < 25.0, "{}", m.eta_seconds);
        let expected = 0.4 * m.eta_score + 0.3 * 1.0 + 0.3 * 0.5;
        assert!((m.score - expected).abs() < 1e-12);
        assert!((m.eta_score - 0.551).abs() < 0.01, "{}", m.eta_score);
    }
}
