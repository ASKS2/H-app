//! Geo maths: haversine distance and ambulance ETA. Mirrors `lib/services/geo.dart`.

/// Earth radius used by the haversine formula, in metres.
pub const EARTH_RADIUS_M: f64 = 6_371_000.0;
/// Straight-line distance is multiplied by this to approximate road distance.
pub const ROAD_FACTOR: f64 = 1.4;
/// Assumed average ambulance speed in Delhi traffic (km/h).
pub const AMBULANCE_SPEED_KMH: f64 = 30.0;
pub const AMBULANCE_SPEED_MPS: f64 = AMBULANCE_SPEED_KMH / 3.6;

/// Default patient location for the demo (Connaught Place).
pub const DEMO_PATIENT: LatLng = LatLng {
    lat: 28.6315,
    lng: 77.2167,
};

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LatLng {
    pub lat: f64,
    pub lng: f64,
}

impl LatLng {
    pub const fn new(lat: f64, lng: f64) -> Self {
        LatLng { lat, lng }
    }
}

fn rad(d: f64) -> f64 {
    d * std::f64::consts::PI / 180.0
}

/// Great-circle distance in metres (haversine).
pub fn meters(a: LatLng, b: LatLng) -> f64 {
    let d_lat = rad(b.lat - a.lat);
    let d_lng = rad(b.lng - a.lng);
    let h = (d_lat / 2.0).sin().powi(2)
        + rad(a.lat).cos() * rad(b.lat).cos() * (d_lng / 2.0).sin().powi(2);
    2.0 * EARTH_RADIUS_M * h.sqrt().min(1.0).asin()
}

/// Estimated driving time in seconds between two points.
pub fn eta_seconds(a: LatLng, b: LatLng) -> f64 {
    meters(a, b) * ROAD_FACTOR / AMBULANCE_SPEED_MPS
}

/// Moves `pos` toward `target` for `dt` simulated seconds; returns true on arrival.
///
/// Straight-line speed is the road speed divided by the road factor, so the time
/// to arrive matches the ETA shown to users. `factor` slows idle patrols.
pub fn step_toward(pos: &mut LatLng, target: LatLng, dt: f64, factor: f64) -> bool {
    let step = AMBULANCE_SPEED_MPS / ROAD_FACTOR * factor * dt;
    let d = meters(*pos, target);
    if step >= d {
        *pos = target;
        return true;
    }
    let f = step / d;
    pos.lat += (target.lat - pos.lat) * f;
    pos.lng += (target.lng - pos.lng) * f;
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    const CP: LatLng = DEMO_PATIENT;
    const AIIMS: LatLng = LatLng::new(28.5672, 77.2100);

    #[test]
    fn same_point_is_zero() {
        assert_eq!(meters(CP, CP), 0.0);
        assert_eq!(eta_seconds(CP, CP), 0.0);
    }

    #[test]
    fn one_degree_of_latitude_is_about_111_km() {
        let d = meters(LatLng::new(0.0, 0.0), LatLng::new(1.0, 0.0));
        // 6371000 * pi / 180, worked out by hand.
        assert!((d - 111_194.93).abs() < 0.01, "{d}");
    }

    #[test]
    fn connaught_place_to_aiims_is_about_7_km() {
        let km = meters(CP, AIIMS) / 1000.0;
        assert!((7.1..7.4).contains(&km), "{km}");
    }

    #[test]
    fn distance_is_symmetric() {
        assert!((meters(CP, AIIMS) - meters(AIIMS, CP)).abs() < 1e-9);
    }

    #[test]
    fn eta_uses_road_factor_and_30_kmh() {
        // 10 km straight line -> 14 km by road at 30 km/h = 1680 s.
        let a = LatLng::new(0.0, 0.0);
        let b = LatLng::new(10_000.0 / 111_194.926_644_558_74, 0.0);
        let eta = eta_seconds(a, b);
        assert!((eta - 1680.0).abs() < 0.01, "{eta}");
    }

    #[test]
    fn step_toward_arrives_exactly_and_never_overshoots() {
        let mut p = CP;
        let mut arrived = false;
        for _ in 0..10_000 {
            if step_toward(&mut p, AIIMS, 5.0, 1.0) {
                arrived = true;
                break;
            }
        }
        assert!(arrived);
        assert_eq!(p, AIIMS);
    }

    #[test]
    fn driving_time_matches_the_eta() {
        // Stepping 1 s at a time must take about eta_seconds in total.
        let mut p = CP;
        let mut t = 0.0;
        while !step_toward(&mut p, AIIMS, 1.0, 1.0) {
            t += 1.0;
        }
        let eta = eta_seconds(CP, AIIMS);
        assert!((t - eta).abs() < 3.0, "{t} vs {eta}");
    }
}
