;; ED Patient Tracker Smart Contract
;; Manages emergency department patient flow, tracking locations, wait times, and disposition

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-invalid-location (err u105))

;; Data Variables
(define-data-var patient-counter uint u0)
(define-data-var total-patients uint u0)
(define-data-var active-patients uint u0)

;; Data Maps
(define-map patients
    { patient-id: uint }
    {
        name: (string-ascii 100),
        age: uint,
        triage-level: (string-ascii 20),
        status: (string-ascii 30),
        current-location: (string-ascii 50),
        admission-time: uint,
        last-update: uint,
        chief-complaint: (string-ascii 200),
        assigned-provider: (optional principal),
        is-active: bool
    }
)

(define-map patient-locations
    { patient-id: uint, sequence: uint }
    {
        location: (string-ascii 50),
        timestamp: uint,
        updated-by: principal
    }
)

(define-map patient-status-history
    { patient-id: uint, sequence: uint }
    {
        status: (string-ascii 30),
        timestamp: uint,
        notes: (string-ascii 200),
        updated-by: principal
    }
)

(define-map location-sequences
    { patient-id: uint }
    { count: uint }
)

(define-map status-sequences
    { patient-id: uint }
    { count: uint }
)

(define-map triage-assessments
    { patient-id: uint }
    {
        esi-level: (string-ascii 10),
        vital-signs: (string-ascii 200),
        triage-time: uint,
        triaged-by: principal,
        chief-complaint: (string-ascii 200)
    }
)

(define-map bed-assignments
    { patient-id: uint }
    {
        bed-number: (string-ascii 20),
        assignment-time: uint,
        assigned-by: principal
    }
)

(define-map disposition-records
    { patient-id: uint }
    {
        disposition-type: (string-ascii 30),
        destination: (string-ascii 100),
        disposition-time: uint,
        notes: (string-ascii 200),
        decided-by: principal
    }
)

(define-map authorized-staff
    { staff-address: principal }
    { 
        role: (string-ascii 30),
        is-active: bool,
        authorized-at: uint
    }
)

(define-map wait-time-metrics
    { patient-id: uint }
    {
        arrival-to-triage: uint,
        triage-to-bed: uint,
        bed-to-provider: uint,
        provider-to-disposition: uint,
        total-ed-time: uint
    }
)

;; Authorization Functions
(define-public (authorize-staff (staff principal) (role (string-ascii 30)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-staff
            { staff-address: staff }
            {
                role: role,
                is-active: true,
                authorized-at: block-height
            }
        ))
    )
)

(define-public (revoke-staff (staff principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (ok (map-set authorized-staff
            { staff-address: staff }
            {
                role: "none",
                is-active: false,
                authorized-at: block-height
            }
        ))
    )
)

(define-read-only (is-authorized (staff principal))
    (match (map-get? authorized-staff { staff-address: staff })
        staff-info (get is-active staff-info)
        false
    )
)

;; Patient Registration
(define-public (register-patient 
    (name (string-ascii 100))
    (age uint)
    (triage-level (string-ascii 20))
    (chief-complaint (string-ascii 200))
)
    (let
        (
            (new-patient-id (+ (var-get patient-counter) u1))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        
        (map-set patients
            { patient-id: new-patient-id }
            {
                name: name,
                age: age,
                triage-level: triage-level,
                status: "Registered",
                current-location: "Waiting Room",
                admission-time: block-height,
                last-update: block-height,
                chief-complaint: chief-complaint,
                assigned-provider: none,
                is-active: true
            }
        )
        
        (map-set location-sequences { patient-id: new-patient-id } { count: u0 })
        (map-set status-sequences { patient-id: new-patient-id } { count: u0 })
        
        (var-set patient-counter new-patient-id)
        (var-set total-patients (+ (var-get total-patients) u1))
        (var-set active-patients (+ (var-get active-patients) u1))
        
        (ok new-patient-id)
    )
)

;; Update Patient Location
(define-public (update-location (patient-id uint) (new-location (string-ascii 50)))
    (let
        (
            (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
            (current-seq (default-to { count: u0 } (map-get? location-sequences { patient-id: patient-id })))
            (new-seq (+ (get count current-seq) u1))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        (asserts! (get is-active patient) err-invalid-status)
        
        (map-set patient-locations
            { patient-id: patient-id, sequence: new-seq }
            {
                location: new-location,
                timestamp: block-height,
                updated-by: tx-sender
            }
        )
        
        (map-set location-sequences { patient-id: patient-id } { count: new-seq })
        
        (map-set patients
            { patient-id: patient-id }
            (merge patient { 
                current-location: new-location,
                last-update: block-height
            })
        )
        
        (ok true)
    )
)

;; Update Patient Status
(define-public (update-status 
    (patient-id uint) 
    (new-status (string-ascii 30))
    (notes (string-ascii 200))
)
    (let
        (
            (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
            (current-seq (default-to { count: u0 } (map-get? status-sequences { patient-id: patient-id })))
            (new-seq (+ (get count current-seq) u1))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        
        (map-set patient-status-history
            { patient-id: patient-id, sequence: new-seq }
            {
                status: new-status,
                timestamp: block-height,
                notes: notes,
                updated-by: tx-sender
            }
        )
        
        (map-set status-sequences { patient-id: patient-id } { count: new-seq })
        
        (map-set patients
            { patient-id: patient-id }
            (merge patient { 
                status: new-status,
                last-update: block-height
            })
        )
        
        (ok true)
    )
)

;; Record Triage Assessment
(define-public (record-triage
    (patient-id uint)
    (esi-level (string-ascii 10))
    (vital-signs (string-ascii 200))
    (chief-complaint (string-ascii 200))
)
    (let
        (
            (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        (asserts! (get is-active patient) err-invalid-status)
        
        (map-set triage-assessments
            { patient-id: patient-id }
            {
                esi-level: esi-level,
                vital-signs: vital-signs,
                triage-time: block-height,
                triaged-by: tx-sender,
                chief-complaint: chief-complaint
            }
        )
        
        (try! (update-status patient-id "Triaged" chief-complaint))
        
        (ok true)
    )
)

;; Assign Bed
(define-public (assign-bed (patient-id uint) (bed-number (string-ascii 20)))
    (let
        (
            (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        (asserts! (get is-active patient) err-invalid-status)
        
        (map-set bed-assignments
            { patient-id: patient-id }
            {
                bed-number: bed-number,
                assignment-time: block-height,
                assigned-by: tx-sender
            }
        )
        
        (try! (update-location patient-id bed-number))
        (try! (update-status patient-id "Bed Assigned" ""))
        
        (ok true)
    )
)

;; Assign Provider
(define-public (assign-provider (patient-id uint) (provider principal))
    (let
        (
            (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        (asserts! (get is-active patient) err-invalid-status)
        
        (map-set patients
            { patient-id: patient-id }
            (merge patient { 
                assigned-provider: (some provider),
                last-update: block-height
            })
        )
        
        (try! (update-status patient-id "Provider Assigned" ""))
        
        (ok true)
    )
)

;; Record Disposition
(define-public (record-disposition
    (patient-id uint)
    (disposition-type (string-ascii 30))
    (destination (string-ascii 100))
    (notes (string-ascii 200))
)
    (let
        (
            (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender)) err-unauthorized)
        (asserts! (get is-active patient) err-invalid-status)
        
        (map-set disposition-records
            { patient-id: patient-id }
            {
                disposition-type: disposition-type,
                destination: destination,
                disposition-time: block-height,
                notes: notes,
                decided-by: tx-sender
            }
        )
        
        (map-set patients
            { patient-id: patient-id }
            (merge patient { 
                is-active: false,
                last-update: block-height
            })
        )
        
        (var-set active-patients (- (var-get active-patients) u1))
        (try! (update-status patient-id disposition-type notes))
        
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-patient (patient-id uint))
    (map-get? patients { patient-id: patient-id })
)

(define-read-only (get-patient-location (patient-id uint) (sequence uint))
    (map-get? patient-locations { patient-id: patient-id, sequence: sequence })
)

(define-read-only (get-patient-status (patient-id uint) (sequence uint))
    (map-get? patient-status-history { patient-id: patient-id, sequence: sequence })
)

(define-read-only (get-triage-assessment (patient-id uint))
    (map-get? triage-assessments { patient-id: patient-id })
)

(define-read-only (get-bed-assignment (patient-id uint))
    (map-get? bed-assignments { patient-id: patient-id })
)

(define-read-only (get-disposition (patient-id uint))
    (map-get? disposition-records { patient-id: patient-id })
)

(define-read-only (get-total-patients)
    (var-get total-patients)
)

(define-read-only (get-active-patients)
    (var-get active-patients)
)

(define-read-only (get-location-sequence-count (patient-id uint))
    (default-to { count: u0 } (map-get? location-sequences { patient-id: patient-id }))
)

(define-read-only (get-status-sequence-count (patient-id uint))
    (default-to { count: u0 } (map-get? status-sequences { patient-id: patient-id }))
)

(define-read-only (get-staff-authorization (staff principal))
    (map-get? authorized-staff { staff-address: staff })
)

