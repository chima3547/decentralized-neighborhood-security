;; title: community-watch-coordinator
;; version: 1.0.0
;; summary: Coordinate neighborhood watch volunteers and manage security patrol schedules
;; description: Track incident reports, facilitate community communication, and ensure neighborhood safety coverage

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u300))
(define-constant ERR_VOLUNTEER_NOT_FOUND (err u301))
(define-constant ERR_PATROL_NOT_FOUND (err u302))
(define-constant ERR_INCIDENT_NOT_FOUND (err u303))
(define-constant ERR_INVALID_TIME_SLOT (err u304))
(define-constant ERR_SLOT_ALREADY_TAKEN (err u305))
(define-constant ERR_INSUFFICIENT_REPUTATION (err u306))
(define-constant ERR_INVALID_PARAMETERS (err u307))
(define-constant MIN_REPUTATION_REQUIRED u50)
(define-constant MAX_PATROL_DURATION u480) ;; 8 hours in minutes
(define-constant REPUTATION_BOOST_PER_PATROL u10)
(define-constant INCIDENT_RESPONSE_REWARD u25)

;; data vars
(define-data-var total-volunteers uint u0)
(define-data-var total-patrols uint u0)
(define-data-var total-incidents uint u0)
(define-data-var neighborhood-safety-score uint u750) ;; out of 1000
(define-data-var emergency-alert-active bool false)

;; data maps
(define-map volunteers
  principal
  {
    registered-block: uint,
    reputation-score: uint,
    total-patrols: uint,
    incidents-reported: uint,
    incidents-responded: uint,
    contact-info: (string-ascii 100),
    skills: (string-ascii 200),
    availability: (string-ascii 50),
    is-verified: bool,
    is-active: bool
  }
)

(define-map patrol-schedules
  uint ;; patrol-id
  {
    volunteer: principal,
    zone: (string-ascii 50),
    start-time: uint,
    end-time: uint,
    patrol-type: (string-ascii 30),
    status: (string-ascii 20),
    notes: (string-ascii 300),
    incidents-encountered: uint,
    completion-rating: uint
  }
)

(define-map incidents
  uint ;; incident-id
  {
    reporter: principal,
    incident-type: (string-ascii 50),
    location: (string-ascii 100),
    description: (string-ascii 500),
    severity-level: uint,
    timestamp: uint,
    status: (string-ascii 20),
    responders: (list 10 principal),
    resolution-notes: (string-ascii 300),
    verified: bool
  }
)

(define-map zone-coverage
  (string-ascii 50) ;; zone name
  {
    active-volunteers: uint,
    scheduled-patrols: uint,
    recent-incidents: uint,
    safety-score: uint,
    last-patrol: uint,
    coverage-gaps: bool
  }
)

(define-map volunteer-ratings
  { volunteer: principal, rater: principal }
  {
    rating: uint,
    feedback: (string-ascii 200),
    patrol-id: uint,
    timestamp: uint
  }
)

(define-map emergency-alerts
  uint ;; alert-id
  {
    issuer: principal,
    alert-type: (string-ascii 30),
    location: (string-ascii 100),
    message: (string-ascii 300),
    severity: uint,
    timestamp: uint,
    acknowledged-by: (list 20 principal),
    resolved: bool
  }
)

;; public functions

;; Register as a neighborhood watch volunteer
(define-public (register-volunteer 
  (contact-info (string-ascii 100))
  (skills (string-ascii 200))
  (availability (string-ascii 50)))
  (let (
    (volunteer-exists (is-some (map-get? volunteers tx-sender)))
  )
    (asserts! (not volunteer-exists) ERR_UNAUTHORIZED)
    (asserts! (> (len contact-info) u0) ERR_INVALID_PARAMETERS)
    
    (map-set volunteers tx-sender {
      registered-block: stacks-block-height,
      reputation-score: u100,
      total-patrols: u0,
      incidents-reported: u0,
      incidents-responded: u0,
      contact-info: contact-info,
      skills: skills,
      availability: availability,
      is-verified: false,
      is-active: true
    })
    (var-set total-volunteers (+ (var-get total-volunteers) u1))
    (ok true)
  )
)

;; Schedule a patrol slot
(define-public (schedule-patrol
  (zone (string-ascii 50))
  (start-time uint)
  (end-time uint)
  (patrol-type (string-ascii 30)))
  (let (
    (patrol-id (+ (var-get total-patrols) u1))
    (volunteer-data (unwrap! (map-get? volunteers tx-sender) ERR_VOLUNTEER_NOT_FOUND))
    (patrol-duration (- end-time start-time))
  )
    (asserts! (get is-active volunteer-data) ERR_UNAUTHORIZED)
    (asserts! (>= (get reputation-score volunteer-data) MIN_REPUTATION_REQUIRED) ERR_INSUFFICIENT_REPUTATION)
    (asserts! (> end-time start-time) ERR_INVALID_TIME_SLOT)
    (asserts! (<= patrol-duration MAX_PATROL_DURATION) ERR_INVALID_TIME_SLOT)
    
    (map-set patrol-schedules patrol-id {
      volunteer: tx-sender,
      zone: zone,
      start-time: start-time,
      end-time: end-time,
      patrol-type: patrol-type,
      status: "scheduled",
      notes: "",
      incidents-encountered: u0,
      completion-rating: u0
    })
    
    ;; Update zone coverage
    (let (
      (zone-data (default-to 
        { active-volunteers: u0, scheduled-patrols: u0, recent-incidents: u0, safety-score: u500, last-patrol: u0, coverage-gaps: true }
        (map-get? zone-coverage zone)
      ))
    )
      (map-set zone-coverage zone (merge zone-data {
        scheduled-patrols: (+ (get scheduled-patrols zone-data) u1)
      }))
    )
    
    (var-set total-patrols patrol-id)
    (ok patrol-id)
  )
)

;; Report an incident
(define-public (report-incident
  (incident-type (string-ascii 50))
  (location (string-ascii 100))
  (description (string-ascii 500))
  (severity-level uint))
  (let (
    (incident-id (+ (var-get total-incidents) u1))
    (volunteer-data (map-get? volunteers tx-sender))
  )
    (asserts! (<= severity-level u5) ERR_INVALID_PARAMETERS)
    (asserts! (> (len description) u0) ERR_INVALID_PARAMETERS)
    
    (map-set incidents incident-id {
      reporter: tx-sender,
      incident-type: incident-type,
      location: location,
      description: description,
      severity-level: severity-level,
      timestamp: stacks-block-height,
      status: "reported",
      responders: (list),
      resolution-notes: "",
      verified: false
    })
    
    ;; Update reporter's incident count if they're a volunteer
    (match volunteer-data
      volunteer-info (map-set volunteers tx-sender (merge volunteer-info {
        incidents-reported: (+ (get incidents-reported volunteer-info) u1)
      }))
      true ;; Not a volunteer, just log the incident
    )
    
    (var-set total-incidents incident-id)
    (if (>= severity-level u4)
      (begin
        (try! (create-emergency-alert "emergency" location "emergency-incident" severity-level))
        true
      )
      true
    )
    (ok incident-id)
  )
)

;; Complete a patrol and submit report
(define-public (complete-patrol
  (patrol-id uint)
  (notes (string-ascii 300))
  (incidents-encountered uint))
  (let (
    (patrol-data (unwrap! (map-get? patrol-schedules patrol-id) ERR_PATROL_NOT_FOUND))
    (volunteer-data (unwrap! (map-get? volunteers tx-sender) ERR_VOLUNTEER_NOT_FOUND))
  )
    (asserts! (is-eq (get volunteer patrol-data) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status patrol-data) "scheduled") ERR_UNAUTHORIZED)
    
    (map-set patrol-schedules patrol-id (merge patrol-data {
      status: "completed",
      notes: notes,
      incidents-encountered: incidents-encountered,
      completion-rating: u0 ;; To be rated by community
    }))
    
    ;; Update volunteer stats and reputation
    (let (
      (new-reputation (+ (get reputation-score volunteer-data) REPUTATION_BOOST_PER_PATROL))
      (new-patrol-count (+ (get total-patrols volunteer-data) u1))
    )
      (map-set volunteers tx-sender (merge volunteer-data {
        total-patrols: new-patrol-count,
        reputation-score: new-reputation
      }))
    )
    
    ;; Update zone coverage
    (let (
      (zone (get zone patrol-data))
      (zone-data (unwrap! (map-get? zone-coverage zone) ERR_UNAUTHORIZED))
    )
      (map-set zone-coverage zone (merge zone-data {
        last-patrol: stacks-block-height,
        coverage-gaps: false
      }))
    )
    
    (ok true)
  )
)

;; Respond to an incident as a volunteer
(define-public (respond-to-incident (incident-id uint))
  (let (
    (incident-data (unwrap! (map-get? incidents incident-id) ERR_INCIDENT_NOT_FOUND))
    (volunteer-data (unwrap! (map-get? volunteers tx-sender) ERR_VOLUNTEER_NOT_FOUND))
  )
    (asserts! (get is-active volunteer-data) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status incident-data) "reported") ERR_UNAUTHORIZED)
    
    ;; Add responder to incident
    (let (
      (current-responders (get responders incident-data))
      (updated-responders (unwrap! (as-max-len? (append current-responders tx-sender) u10) ERR_INVALID_PARAMETERS))
    )
      (map-set incidents incident-id (merge incident-data {
        responders: updated-responders,
        status: "responding"
      }))
    )
    
    ;; Update volunteer response count and reputation
    (let (
      (response-bonus (if (>= (get severity-level incident-data) u3) INCIDENT_RESPONSE_REWARD u10))
    )
      (map-set volunteers tx-sender (merge volunteer-data {
        incidents-responded: (+ (get incidents-responded volunteer-data) u1),
        reputation-score: (+ (get reputation-score volunteer-data) response-bonus)
      }))
    )
    
    (ok true)
  )
)

;; Create emergency alert for high-severity incidents
(define-public (create-emergency-alert
  (alert-type (string-ascii 30))
  (location (string-ascii 100))
  (message (string-ascii 300))
  (severity uint))
  (let (
    (alert-id stacks-block-height) ;; Use block height as unique ID
  )
    (asserts! (>= severity u4) ERR_INVALID_PARAMETERS)
    
    (map-set emergency-alerts alert-id {
      issuer: tx-sender,
      alert-type: alert-type,
      location: location,
      message: message,
      severity: severity,
      timestamp: stacks-block-height,
      acknowledged-by: (list),
      resolved: false
    })
    
    (var-set emergency-alert-active true)
    (ok alert-id)
  )
)

;; read only functions

;; Get volunteer information
(define-read-only (get-volunteer-info (volunteer principal))
  (map-get? volunteers volunteer)
)

;; Get patrol schedule information
(define-read-only (get-patrol-info (patrol-id uint))
  (map-get? patrol-schedules patrol-id)
)

;; Get incident information
(define-read-only (get-incident-info (incident-id uint))
  (map-get? incidents incident-id)
)

;; Get zone coverage status
(define-read-only (get-zone-coverage (zone (string-ascii 50)))
  (map-get? zone-coverage zone)
)

;; Get neighborhood safety statistics
(define-read-only (get-safety-stats)
  {
    total-volunteers: (var-get total-volunteers),
    total-patrols: (var-get total-patrols),
    total-incidents: (var-get total-incidents),
    neighborhood-safety-score: (var-get neighborhood-safety-score),
    emergency-alert-active: (var-get emergency-alert-active)
  }
)

;; Check if volunteer can schedule patrol in zone
(define-read-only (can-schedule-patrol (volunteer principal) (zone (string-ascii 50)) (start-time uint))
  (match (map-get? volunteers volunteer)
    volunteer-data (and 
      (get is-active volunteer-data)
      (>= (get reputation-score volunteer-data) MIN_REPUTATION_REQUIRED)
      (> start-time stacks-block-height)
    )
    false
  )
)

;; Get emergency alert information
(define-read-only (get-emergency-alert (alert-id uint))
  (map-get? emergency-alerts alert-id)
)

;; Calculate zone safety score based on recent activity
(define-read-only (calculate-zone-safety (zone (string-ascii 50)))
  (match (map-get? zone-coverage zone)
    zone-data (let (
      (base-score u500)
      (patrol-bonus (* (get scheduled-patrols zone-data) u20))
      (incident-penalty (* (get recent-incidents zone-data) u30))
      (coverage-bonus (if (get coverage-gaps zone-data) u0 u100))
    )
      (some (+ (+ base-score patrol-bonus) (+ coverage-bonus (- u0 incident-penalty))))
    )
    none
  )
)
