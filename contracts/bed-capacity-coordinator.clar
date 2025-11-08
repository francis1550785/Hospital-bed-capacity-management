;; title: bed-capacity-coordinator
;; version: 1.0.0
;; summary: Monitor bed availability, coordinate patient admissions, facilitate transfers, optimize capacity utilization, and track occupancy rates
;; description: Healthcare operations platform tracking real-time bed availability, patient admissions, and transfer coordination across facilities

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-bed-not-found (err u102))
(define-constant err-bed-occupied (err u103))
(define-constant err-bed-not-available (err u104))
(define-constant err-patient-not-found (err u105))
(define-constant err-invalid-status (err u106))
(define-constant err-facility-not-found (err u107))
(define-constant err-transfer-not-found (err u108))
(define-constant err-invalid-transfer (err u109))
(define-constant err-already-exists (err u110))

;; Bed status constants
(define-constant status-available u1)
(define-constant status-occupied u2)
(define-constant status-maintenance u3)
(define-constant status-reserved u4)

;; Transfer status constants
(define-constant transfer-pending u1)
(define-constant transfer-approved u2)
(define-constant transfer-completed u3)
(define-constant transfer-cancelled u4)

;; Data Variables
(define-data-var bed-counter uint u0)
(define-data-var patient-counter uint u0)
(define-data-var transfer-counter uint u0)
(define-data-var facility-counter uint u0)

;; Data Maps

;; Facilities map
(define-map facilities
  { facility-id: uint }
  {
    name: (string-ascii 100),
    total-beds: uint,
    occupied-beds: uint,
    active: bool,
    admin: principal
  }
)

;; Beds map
(define-map beds
  { bed-id: uint }
  {
    facility-id: uint,
    department: (string-ascii 50),
    bed-type: (string-ascii 50),
    status: uint,
    equipment: (string-ascii 200),
    patient-id: (optional uint)
  }
)

;; Patients map
(define-map patients
  { patient-id: uint }
  {
    name: (string-ascii 100),
    admission-date: uint,
    discharge-date: (optional uint),
    current-bed-id: (optional uint),
    facility-id: uint,
    active: bool
  }
)

;; Transfers map
(define-map transfers
  { transfer-id: uint }
  {
    patient-id: uint,
    origin-facility: uint,
    destination-facility: uint,
    origin-bed: uint,
    destination-bed: (optional uint),
    status: uint,
    requested-at: uint,
    completed-at: (optional uint)
  }
)

;; Authorization map
(define-map authorized-users
  { user: principal }
  { facility-id: uint, role: (string-ascii 20) }
)

;; Public Functions

;; Add a new facility
(define-public (add-facility (name (string-ascii 100)) (total-beds uint))
  (let
    (
      (facility-id (+ (var-get facility-counter) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? facilities { facility-id: facility-id })) err-already-exists)
    (map-set facilities
      { facility-id: facility-id }
      {
        name: name,
        total-beds: total-beds,
        occupied-beds: u0,
        active: true,
        admin: tx-sender
      }
    )
    (var-set facility-counter facility-id)
    (ok facility-id)
  )
)

;; Register a new bed
(define-public (register-bed (facility-id uint) (department (string-ascii 50)) (bed-type (string-ascii 50)) (equipment (string-ascii 200)))
  (let
    (
      (bed-id (+ (var-get bed-counter) u1))
      (facility (unwrap! (map-get? facilities { facility-id: facility-id }) err-facility-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender facility-id)) err-not-authorized)
    (asserts! (get active facility) err-facility-not-found)
    (map-set beds
      { bed-id: bed-id }
      {
        facility-id: facility-id,
        department: department,
        bed-type: bed-type,
        status: status-available,
        equipment: equipment,
        patient-id: none
      }
    )
    (var-set bed-counter bed-id)
    (ok bed-id)
  )
)

;; Update bed status
(define-public (update-bed-status (bed-id uint) (new-status uint))
  (let
    (
      (bed (unwrap! (map-get? beds { bed-id: bed-id }) err-bed-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender (get facility-id bed))) err-not-authorized)
    (asserts! (or (is-eq new-status status-available) 
                  (is-eq new-status status-occupied)
                  (is-eq new-status status-maintenance)
                  (is-eq new-status status-reserved)) err-invalid-status)
    (map-set beds
      { bed-id: bed-id }
      (merge bed { status: new-status })
    )
    (ok true)
  )
)

;; Admit a patient
(define-public (admit-patient (facility-id uint) (bed-id uint) (patient-name (string-ascii 100)))
  (let
    (
      (patient-id (+ (var-get patient-counter) u1))
      (bed (unwrap! (map-get? beds { bed-id: bed-id }) err-bed-not-found))
      (facility (unwrap! (map-get? facilities { facility-id: facility-id }) err-facility-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender facility-id)) err-not-authorized)
    (asserts! (is-eq (get facility-id bed) facility-id) err-bed-not-found)
    (asserts! (is-eq (get status bed) status-available) err-bed-not-available)
    (asserts! (get active facility) err-facility-not-found)
    
    ;; Create patient record
    (map-set patients
      { patient-id: patient-id }
      {
        name: patient-name,
        admission-date: stacks-block-height,
        discharge-date: none,
        current-bed-id: (some bed-id),
        facility-id: facility-id,
        active: true
      }
    )
    
    ;; Update bed status and assign patient
    (map-set beds
      { bed-id: bed-id }
      (merge bed { status: status-occupied, patient-id: (some patient-id) })
    )
    
    ;; Update facility occupied beds count
    (map-set facilities
      { facility-id: facility-id }
      (merge facility { occupied-beds: (+ (get occupied-beds facility) u1) })
    )
    
    (var-set patient-counter patient-id)
    (ok patient-id)
  )
)

;; Discharge a patient
(define-public (discharge-patient (patient-id uint))
  (let
    (
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-patient-not-found))
      (bed-id (unwrap! (get current-bed-id patient) err-bed-not-found))
      (bed (unwrap! (map-get? beds { bed-id: bed-id }) err-bed-not-found))
      (facility (unwrap! (map-get? facilities { facility-id: (get facility-id patient) }) err-facility-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender (get facility-id patient))) err-not-authorized)
    (asserts! (get active patient) err-patient-not-found)
    
    ;; Update patient record
    (map-set patients
      { patient-id: patient-id }
      (merge patient { discharge-date: (some stacks-block-height), current-bed-id: none, active: false })
    )
    
    ;; Update bed status
    (map-set beds
      { bed-id: bed-id }
      (merge bed { status: status-available, patient-id: none })
    )
    
    ;; Update facility occupied beds count
    (map-set facilities
      { facility-id: (get facility-id patient) }
      (merge facility { occupied-beds: (- (get occupied-beds facility) u1) })
    )
    
    (ok true)
  )
)

;; Initiate patient transfer
(define-public (initiate-transfer (patient-id uint) (destination-facility uint))
  (let
    (
      (transfer-id (+ (var-get transfer-counter) u1))
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-patient-not-found))
      (origin-bed-id (unwrap! (get current-bed-id patient) err-bed-not-found))
      (dest-facility (unwrap! (map-get? facilities { facility-id: destination-facility }) err-facility-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender (get facility-id patient))) err-not-authorized)
    (asserts! (get active patient) err-patient-not-found)
    (asserts! (get active dest-facility) err-facility-not-found)
    (asserts! (not (is-eq (get facility-id patient) destination-facility)) err-invalid-transfer)
    
    (map-set transfers
      { transfer-id: transfer-id }
      {
        patient-id: patient-id,
        origin-facility: (get facility-id patient),
        destination-facility: destination-facility,
        origin-bed: origin-bed-id,
        destination-bed: none,
        status: transfer-pending,
        requested-at: stacks-block-height,
        completed-at: none
      }
    )
    
    (var-set transfer-counter transfer-id)
    (ok transfer-id)
  )
)

;; Complete patient transfer
(define-public (complete-transfer (transfer-id uint) (destination-bed-id uint))
  (let
    (
      (transfer (unwrap! (map-get? transfers { transfer-id: transfer-id }) err-transfer-not-found))
      (patient-id (get patient-id transfer))
      (patient (unwrap! (map-get? patients { patient-id: patient-id }) err-patient-not-found))
      (origin-bed (unwrap! (map-get? beds { bed-id: (get origin-bed transfer) }) err-bed-not-found))
      (dest-bed (unwrap! (map-get? beds { bed-id: destination-bed-id }) err-bed-not-found))
      (origin-facility (unwrap! (map-get? facilities { facility-id: (get origin-facility transfer) }) err-facility-not-found))
      (dest-facility (unwrap! (map-get? facilities { facility-id: (get destination-facility transfer) }) err-facility-not-found))
    )
    (asserts! (or (is-eq tx-sender contract-owner) (is-authorized tx-sender (get destination-facility transfer))) err-not-authorized)
    (asserts! (is-eq (get status transfer) transfer-pending) err-invalid-transfer)
    (asserts! (is-eq (get facility-id dest-bed) (get destination-facility transfer)) err-bed-not-found)
    (asserts! (is-eq (get status dest-bed) status-available) err-bed-not-available)
    
    ;; Update origin bed
    (map-set beds
      { bed-id: (get origin-bed transfer) }
      (merge origin-bed { status: status-available, patient-id: none })
    )
    
    ;; Update destination bed
    (map-set beds
      { bed-id: destination-bed-id }
      (merge dest-bed { status: status-occupied, patient-id: (some patient-id) })
    )
    
    ;; Update patient record
    (map-set patients
      { patient-id: patient-id }
      (merge patient { current-bed-id: (some destination-bed-id), facility-id: (get destination-facility transfer) })
    )
    
    ;; Update origin facility
    (map-set facilities
      { facility-id: (get origin-facility transfer) }
      (merge origin-facility { occupied-beds: (- (get occupied-beds origin-facility) u1) })
    )
    
    ;; Update destination facility
    (map-set facilities
      { facility-id: (get destination-facility transfer) }
      (merge dest-facility { occupied-beds: (+ (get occupied-beds dest-facility) u1) })
    )
    
    ;; Update transfer record
    (map-set transfers
      { transfer-id: transfer-id }
      (merge transfer { destination-bed: (some destination-bed-id), status: transfer-completed, completed-at: (some stacks-block-height) })
    )
    
    (ok true)
  )
)

;; Authorize a user
(define-public (authorize-user (user principal) (facility-id uint) (role (string-ascii 20)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-set authorized-users
      { user: user }
      { facility-id: facility-id, role: role }
    )
    (ok true)
  )
)

;; Revoke authorization
(define-public (revoke-authorization (user principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (map-delete authorized-users { user: user })
    (ok true)
  )
)

;; Read-only Functions

;; Get bed information
(define-read-only (get-bed-info (bed-id uint))
  (map-get? beds { bed-id: bed-id })
)

;; Get patient information
(define-read-only (get-patient-info (patient-id uint))
  (map-get? patients { patient-id: patient-id })
)

;; Get facility information
(define-read-only (get-facility-info (facility-id uint))
  (map-get? facilities { facility-id: facility-id })
)

;; Get transfer information
(define-read-only (get-transfer-info (transfer-id uint))
  (map-get? transfers { transfer-id: transfer-id })
)

;; Get occupancy rate for a facility
(define-read-only (get-occupancy-rate (facility-id uint))
  (match (map-get? facilities { facility-id: facility-id })
    facility
      (let
        (
          (total (get total-beds facility))
          (occupied (get occupied-beds facility))
        )
        (if (> total u0)
          (ok { total-beds: total, occupied-beds: occupied, rate: (/ (* occupied u100) total) })
          (ok { total-beds: u0, occupied-beds: u0, rate: u0 })
        )
      )
    err-facility-not-found
  )
)

;; Get available beds count for a facility
(define-read-only (get-available-beds-count (facility-id uint))
  (match (map-get? facilities { facility-id: facility-id })
    facility
      (ok (- (get total-beds facility) (get occupied-beds facility)))
    err-facility-not-found
  )
)

;; Check if user is authorized
(define-read-only (is-user-authorized (user principal) (facility-id uint))
  (match (map-get? authorized-users { user: user })
    auth-info (is-eq (get facility-id auth-info) facility-id)
    false
  )
)

;; Get current counters (for debugging/admin)
(define-read-only (get-counters)
  (ok {
    beds: (var-get bed-counter),
    patients: (var-get patient-counter),
    transfers: (var-get transfer-counter),
    facilities: (var-get facility-counter)
  })
)

;; Private Functions

;; Check if user is authorized for a facility
(define-private (is-authorized (user principal) (facility-id uint))
  (match (map-get? authorized-users { user: user })
    auth-info (is-eq (get facility-id auth-info) facility-id)
    false
  )
)

