//! Simulated Delhi NCR hospitals and ambulance fleet. Mirrors `lib/data/delhi_data.dart`.
//!
//! Names and approximate locations are real; bed counts and specialties are
//! invented for the demo. The ids, coordinates, specialties and capacities are
//! part of the API contract.

use crate::geo::LatLng;
use crate::models::{AmbState, Condition, Hospital};
use crate::world::Unit;
use rand::rngs::StdRng;
use rand::Rng;

use Condition::{
    Breathing as BR, Burns as BU, Cardiac as C, Maternity as M, Stroke as ST, Trauma as T,
};

struct Seed {
    id: &'static str,
    name: &'static str,
    area: &'static str,
    lat: f64,
    lng: f64,
    specialties: &'static [Condition],
    capacity: i64,
}

const HOSPITALS: &[Seed] = &[
    Seed {
        id: "aiims",
        name: "AIIMS Delhi",
        area: "Ansari Nagar",
        lat: 28.5672,
        lng: 77.2100,
        specialties: &[C, ST, T, BU, BR, M],
        capacity: 40,
    },
    Seed {
        id: "safdarjung",
        name: "Safdarjung Hospital",
        area: "Ansari Nagar West",
        lat: 28.5686,
        lng: 77.2067,
        specialties: &[C, T, BU, BR, M],
        capacity: 36,
    },
    Seed {
        id: "gangaram",
        name: "Sir Ganga Ram Hospital",
        area: "Rajinder Nagar",
        lat: 28.6384,
        lng: 77.1888,
        specialties: &[C, ST, T, BR, M],
        capacity: 30,
    },
    Seed {
        id: "lnjp",
        name: "Lok Nayak Hospital",
        area: "Delhi Gate",
        lat: 28.6366,
        lng: 77.2394,
        specialties: &[T, BU, BR, M],
        capacity: 34,
    },
    Seed {
        id: "rml",
        name: "Dr RML Hospital",
        area: "Baba Kharak Singh Marg",
        lat: 28.6258,
        lng: 77.2007,
        specialties: &[C, ST, T, M],
        capacity: 28,
    },
    Seed {
        id: "maxsaket",
        name: "Max Super Speciality Hospital",
        area: "Saket",
        lat: 28.5276,
        lng: 77.2119,
        specialties: &[C, ST, T, BR],
        capacity: 26,
    },
    Seed {
        id: "escorts",
        name: "Fortis Escorts Heart Institute",
        area: "Okhla",
        lat: 28.5603,
        lng: 77.2740,
        specialties: &[C, ST],
        capacity: 20,
    },
    Seed {
        id: "apollo",
        name: "Indraprastha Apollo Hospital",
        area: "Sarita Vihar",
        lat: 28.5411,
        lng: 77.2837,
        specialties: &[C, ST, T, BR, M],
        capacity: 30,
    },
    Seed {
        id: "blk",
        name: "BLK-Max Super Speciality Hospital",
        area: "Pusa Road",
        lat: 28.6439,
        lng: 77.1795,
        specialties: &[C, ST, BR, M],
        capacity: 24,
    },
    Seed {
        id: "gtb",
        name: "GTB Hospital",
        area: "Dilshad Garden",
        lat: 28.6838,
        lng: 77.3068,
        specialties: &[T, BU, BR],
        capacity: 28,
    },
    Seed {
        id: "medanta",
        name: "Medanta - The Medicity",
        area: "Gurugram",
        lat: 28.4396,
        lng: 77.0427,
        specialties: &[C, ST, T],
        capacity: 26,
    },
];

/// Number of ambulances in the fleet.
pub const FLEET_SIZE: usize = 15;

const LAT_MIN: f64 = 28.50;
const LAT_MAX: f64 = 28.70;
const LNG_MIN: f64 = 77.10;
const LNG_MAX: f64 = 77.30;

/// A random point inside the Delhi demo area.
pub fn random_delhi_point(rng: &mut StdRng) -> LatLng {
    LatLng::new(
        LAT_MIN + rng.gen_range(0.0..1.0) * (LAT_MAX - LAT_MIN),
        LNG_MIN + rng.gen_range(0.0..1.0) * (LNG_MAX - LNG_MIN),
    )
}

/// The 11 hospitals with a randomised free-bed count, like the app does.
pub fn seed_hospitals(rng: &mut StdRng) -> Vec<Hospital> {
    HOSPITALS
        .iter()
        .map(|s| {
            let spread = ((s.capacity as f64) * 0.45).round() as i64;
            let free = (3 + rng.gen_range(0..spread)).clamp(0, s.capacity);
            Hospital {
                id: s.id.to_string(),
                name: s.name.to_string(),
                area: s.area.to_string(),
                lat: s.lat,
                lng: s.lng,
                specialties: s.specialties.to_vec(),
                capacity: s.capacity,
                free_beds: free,
            }
        })
        .collect()
}

/// The ambulance fleet, spread over the demo area. Every fifth unit starts busy.
pub fn seed_ambulances(rng: &mut StdRng, count: usize) -> Vec<Unit> {
    (0..count)
        .map(|i| {
            let n = format!("{:02}", i + 1);
            let mut unit = Unit::new(
                format!("amb{n}"),
                format!("DL-AMB-{n}"),
                random_delhi_point(rng),
            );
            if i % 5 == 4 {
                unit.state = AmbState::Busy;
                unit.busy_remaining = 60.0 + rng.gen_range(0..240) as f64;
            }
            unit
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use rand::SeedableRng;

    #[test]
    fn eleven_hospitals_and_fifteen_units() {
        let mut rng = StdRng::seed_from_u64(7);
        let hs = seed_hospitals(&mut rng);
        let units = seed_ambulances(&mut rng, FLEET_SIZE);
        assert_eq!(hs.len(), 11);
        assert_eq!(units.len(), 15);
        assert_eq!(units[0].id, "amb01");
        assert_eq!(units[14].callsign, "DL-AMB-15");
        assert_eq!(
            units.iter().filter(|u| u.state == AmbState::Busy).count(),
            3
        );
        assert!(hs
            .iter()
            .all(|h| h.free_beds >= 3 && h.free_beds <= h.capacity));
    }

    #[test]
    fn contract_values_for_aiims() {
        let hs = seed_hospitals(&mut StdRng::seed_from_u64(1));
        let a = hs.iter().find(|h| h.id == "aiims").unwrap();
        assert_eq!((a.lat, a.lng, a.capacity), (28.5672, 77.2100, 40));
        assert_eq!(a.specialties.len(), 6);
    }
}
