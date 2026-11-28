import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

enum Role { citizen, crew, hospital }

enum Condition { cardiac, stroke, trauma, burns, breathing, maternity, other }

extension ConditionX on Condition {
  String get label => switch (this) {
        Condition.cardiac => 'Cardiac',
        Condition.stroke => 'Stroke',
        Condition.trauma => 'Accident / trauma',
        Condition.burns => 'Burns',
        Condition.breathing => 'Breathing',
        Condition.maternity => 'Maternity',
        Condition.other => 'Other',
      };

  IconData get icon => switch (this) {
        Condition.cardiac => Icons.favorite,
        Condition.stroke => Icons.psychology,
        Condition.trauma => Icons.car_crash,
        Condition.burns => Icons.local_fire_department,
        Condition.breathing => Icons.air,
        Condition.maternity => Icons.pregnant_woman,
        Condition.other => Icons.medical_services,
      };
}

enum Severity { critical, serious, stable }

extension SeverityX on Severity {
  String get label => switch (this) {
        Severity.critical => 'Critical',
        Severity.serious => 'Serious',
        Severity.stable => 'Stable',
      };

  Color get color => switch (this) {
        Severity.critical => const Color(0xFFE63946),
        Severity.serious => const Color(0xFFF5A524),
        Severity.stable => const Color(0xFF14A89B),
      };
}

/// The five tracked steps from the pitch (slide 4).
enum RequestStatus { requested, dispatched, enRoute, arrived, handedOver }

extension RequestStatusX on RequestStatus {
  String get label => switch (this) {
        RequestStatus.requested => 'Requested',
        RequestStatus.dispatched => 'Dispatched',
        RequestStatus.enRoute => 'En route',
        RequestStatus.arrived => 'Arrived',
        RequestStatus.handedOver => 'Handed over',
      };

  String get hint => switch (this) {
        RequestStatus.requested => 'Emergency logged',
        RequestStatus.dispatched => 'Ambulance heading to patient',
        RequestStatus.enRoute => 'Patient on board, heading to hospital',
        RequestStatus.arrived => 'At the hospital',
        RequestStatus.handedOver => 'Care handed to the hospital team',
      };
}

enum AmbulanceState { available, toScene, atScene, toHospital, atHospital, busy }

extension AmbulanceStateX on AmbulanceState {
  String get label => switch (this) {
        AmbulanceState.available => 'Available',
        AmbulanceState.toScene => 'Heading to patient',
        AmbulanceState.atScene => 'At patient',
        AmbulanceState.toHospital => 'Taking patient to hospital',
        AmbulanceState.atHospital => 'At hospital',
        AmbulanceState.busy => 'Busy (other call)',
      };
}

class Hospital {
  Hospital({
    required this.id,
    required this.name,
    required this.area,
    required this.location,
    required this.specialties,
    required this.capacity,
    required this.freeBeds,
  });

  final String id;
  final String name;
  final String area;
  final LatLng location;
  final Set<Condition> specialties;

  /// Total emergency beds (simulated).
  final int capacity;

  /// Free emergency beds right now (simulated, drifts over time).
  int freeBeds;

  /// "Other" emergencies go to any hospital.
  bool supports(Condition c) => c == Condition.other || specialties.contains(c);
}

class Ambulance {
  Ambulance({
    required this.id,
    required this.callsign,
    required this.position,
    this.state = AmbulanceState.available,
  });

  final String id;
  final String callsign;
  LatLng position;
  AmbulanceState state;
  String? requestId;

  /// Seconds left before a "busy" unit becomes available again.
  double busyRemaining = 0;

  /// Where an idle unit is patrolling to.
  LatLng? wanderTarget;
}

class Vitals {
  Vitals({this.heartRate, this.systolic, this.diastolic, this.spo2, this.note = '', DateTime? at})
      : at = at ?? DateTime.now();

  final int? heartRate;
  final int? systolic;
  final int? diastolic;
  final int? spo2;
  final String note;
  final DateTime at;

  String get summary {
    final parts = <String>[
      if (heartRate != null) 'HR $heartRate',
      if (systolic != null && diastolic != null) 'BP $systolic/$diastolic',
      if (spo2 != null) 'SpO2 $spo2%',
    ];
    return parts.join('  ·  ');
  }
}

class EmergencyRequest {
  EmergencyRequest({
    required this.id,
    required this.patientName,
    required this.age,
    required this.condition,
    required this.severity,
    required this.notes,
    required this.location,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now() {
    timeline[RequestStatus.requested] = this.createdAt;
  }

  final String id;
  final String patientName;
  final int? age;
  final Condition condition;
  final Severity severity;
  final String notes;
  final LatLng location;
  final DateTime createdAt;

  RequestStatus status = RequestStatus.requested;
  String? hospitalId;
  String? ambulanceId;

  /// True while no ambulance is free and the request sits in the queue.
  bool waitingForUnit = false;

  /// Simulated seconds the ambulance has spent at the patient.
  double sceneDwell = 0;

  final List<Vitals> vitals = [];
  final Map<RequestStatus, DateTime> timeline = {};

  bool get isOpen => status != RequestStatus.handedOver;
}

class HospitalMatch {
  HospitalMatch({
    required this.hospital,
    required this.distanceKm,
    required this.etaSeconds,
    required this.etaScore,
    required this.specialtyScore,
    required this.bedScore,
    required this.score,
    required this.suitable,
  });

  final Hospital hospital;
  final double distanceKm;
  final double etaSeconds;
  final double etaScore;
  final double specialtyScore;
  final double bedScore;

  /// Weighted 0..1 score: ETA 40%, specialty 30%, free beds 30%.
  final double score;

  /// False when the hospital lacks the specialty or has no free beds.
  final bool suitable;
}
