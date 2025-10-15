;; title: privacy-preserving-surveillance
;; version: 1.0.0
;; summary: Manage shared security camera access with privacy controls and selective footage sharing
;; description: Enable selective footage sharing, coordinate with emergency services, maintain evidence integrity, and protect resident privacy

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u400))
(define-constant ERR_CAMERA_NOT_FOUND (err u401))
(define-constant ERR_ACCESS_DENIED (err u402))
(define-constant ERR_INVALID_PERMISSIONS (err u403))
(define-constant ERR_FOOTAGE_NOT_FOUND (err u404))
(define-constant ERR_CONSENT_REQUIRED (err u405))
(define-constant ERR_INVALID_TIMEFRAME (err u406))
(define-constant ERR_EVIDENCE_SEALED (err u407))
(define-constant EMERGENCY_ACCESS_DURATION u144) ;; 24 hours in blocks
(define-constant MAX_SHARED_CAMERAS u50)
(define-constant MIN_CONSENT_THRESHOLD u1) ;; Minimum consents required
(define-constant FOOTAGE_RETENTION_PERIOD u4320) ;; 30 days in blocks

;; data vars
(define-data-var total-cameras uint u0)
(define-data-var total-footage-requests uint u0)
(define-data-var emergency-mode-active bool false)
(define-data-var community-privacy-score uint u850) ;; out of 1000

;; data maps
(define-map cameras
  uint ;; camera-id
  {
    owner: principal,
    location: (string-ascii 100),
    camera-type: (string-ascii 30),
    privacy-level: uint,
    is-active: bool,
    sharing-enabled: bool,
    emergency-access: bool,
    installation-block: uint,
    last-maintenance: uint,
    authorized-viewers: (list 20 principal)
  }
)

(define-map footage-metadata
  { camera-id: uint, timestamp: uint }
  {
    owner: principal,
    duration: uint,
    quality: (string-ascii 20),
    encrypted-hash: (string-ascii 64),
    privacy-tags: (list 10 (string-ascii 20)),
    access-level: uint,
    retention-expires: uint,
    evidence-sealed: bool
  }
)

(define-map access-permissions
  { camera-id: uint, requester: principal }
  {
    permission-type: (string-ascii 30),
    granted-by: principal,
    start-time: uint,
    end-time: uint,
    purpose: (string-ascii 200),
    conditions: (string-ascii 300),
    revoked: bool
  }
)

(define-map footage-requests
  uint ;; request-id
  {
    requester: principal,
    requester-type: (string-ascii 30),
    camera-id: uint,
    timeframe-start: uint,
    timeframe-end: uint,
    purpose: (string-ascii 200),
    urgency-level: uint,
    status: (string-ascii 20),
    consents-received: (list 10 principal),
    consents-required: uint,
    approved-by: (optional principal),
    evidence-reference: (optional (string-ascii 64))
  }
)

(define-map privacy-consents
  { camera-owner: principal, footage-requester: principal }
  {
    consent-given: bool,
    consent-timestamp: uint,
    consent-duration: uint,
    specific-purposes: (list 5 (string-ascii 50)),
    restrictions: (string-ascii 300),
    revocable: bool
  }
)

(define-map evidence-chain
  (string-ascii 64) ;; evidence-hash
  {
    original-camera: uint,
    chain-of-custody: (list 10 principal),
    verification-signatures: (list 5 (string-ascii 130)),
    creation-timestamp: uint,
    last-access: uint,
    integrity-verified: bool,
    court-admissible: bool
  }
)

(define-map emergency-authorizations
  uint ;; emergency-id
  {
    authorizing-official: principal,
    incident-reference: (string-ascii 100),
    access-scope: (string-ascii 200),
    authorization-timestamp: uint,
    expiry-timestamp: uint,
    cameras-accessed: (list 20 uint),
    justified: bool,
    post-review-status: (string-ascii 30)
  }
)

;; public functions

;; Register a security camera for potential sharing
(define-public (register-camera
  (location (string-ascii 100))
  (camera-type (string-ascii 30))
  (privacy-level uint)
  (sharing-enabled bool)
  (emergency-access bool))
  (let (
    (camera-id (+ (var-get total-cameras) u1))
  )
    (asserts! (<= privacy-level u5) ERR_INVALID_PERMISSIONS)
    (asserts! (> (len location) u0) ERR_UNAUTHORIZED)
    
    (map-set cameras camera-id {
      owner: tx-sender,
      location: location,
      camera-type: camera-type,
      privacy-level: privacy-level,
      is-active: true,
      sharing-enabled: sharing-enabled,
      emergency-access: emergency-access,
      installation-block: stacks-block-height,
      last-maintenance: stacks-block-height,
      authorized-viewers: (list)
    })
    
    (var-set total-cameras camera-id)
    (ok camera-id)
  )
)

;; Request access to camera footage
(define-public (request-footage-access
  (camera-id uint)
  (timeframe-start uint)
  (timeframe-end uint)
  (purpose (string-ascii 200))
  (urgency-level uint))
  (let (
    (request-id (+ (var-get total-footage-requests) u1))
    (camera-data (unwrap! (map-get? cameras camera-id) ERR_CAMERA_NOT_FOUND))
    (consents-required (if (> urgency-level u3) u1 u2)) ;; Emergency requires fewer consents
  )
    (asserts! (get sharing-enabled camera-data) ERR_ACCESS_DENIED)
    (asserts! (> timeframe-end timeframe-start) ERR_INVALID_TIMEFRAME)
    (asserts! (<= urgency-level u5) ERR_UNAUTHORIZED)
    
    (map-set footage-requests request-id {
      requester: tx-sender,
      requester-type: "community",
      camera-id: camera-id,
      timeframe-start: timeframe-start,
      timeframe-end: timeframe-end,
      purpose: purpose,
      urgency-level: urgency-level,
      status: "pending",
      consents-received: (list),
      consents-required: consents-required,
      approved-by: none,
      evidence-reference: none
    })
    
    (var-set total-footage-requests request-id)
    (ok request-id)
  )
)

;; Grant consent for footage sharing
(define-public (grant-footage-consent
  (request-id uint)
  (consent-duration uint)
  (restrictions (string-ascii 300)))
  (let (
    (request-data (unwrap! (map-get? footage-requests request-id) ERR_FOOTAGE_NOT_FOUND))
    (camera-data (unwrap! (map-get? cameras (get camera-id request-data)) ERR_CAMERA_NOT_FOUND))
  )
    (asserts! (is-eq (get owner camera-data) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status request-data) "pending") ERR_UNAUTHORIZED)
    
    ;; Record consent
    (map-set privacy-consents 
      { camera-owner: tx-sender, footage-requester: (get requester request-data) }
      {
        consent-given: true,
        consent-timestamp: stacks-block-height,
        consent-duration: consent-duration,
        specific-purposes: (list),
        restrictions: restrictions,
        revocable: true
      }
    )
    
    ;; Update request with consent
    (let (
      (current-consents (get consents-received request-data))
      (updated-consents (unwrap! (as-max-len? (append current-consents tx-sender) u10) ERR_UNAUTHORIZED))
    )
      (map-set footage-requests request-id (merge request-data {
        consents-received: updated-consents,
        status: (if (>= (len updated-consents) (get consents-required request-data))
          "approved"
          "pending"
        )
      }))
    )
    
    (ok true)
  )
)

;; Create emergency authorization for immediate access
(define-public (create-emergency-authorization
  (incident-reference (string-ascii 100))
  (access-scope (string-ascii 200))
  (cameras-list (list 20 uint)))
  (let (
    (emergency-id stacks-block-height)
  )
    ;; Only authorized emergency responders can create authorizations
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    (map-set emergency-authorizations emergency-id {
      authorizing-official: tx-sender,
      incident-reference: incident-reference,
      access-scope: access-scope,
      authorization-timestamp: stacks-block-height,
      expiry-timestamp: (+ stacks-block-height EMERGENCY_ACCESS_DURATION),
      cameras-accessed: cameras-list,
      justified: true,
      post-review-status: "pending-review"
    })
    
    (var-set emergency-mode-active true)
    (ok emergency-id)
  )
)

;; Submit footage as evidence with integrity protection
(define-public (submit-evidence
  (camera-id uint)
  (footage-hash (string-ascii 64))
  (incident-reference (string-ascii 100))
  (chain-of-custody (list 10 principal)))
  (let (
    (camera-data (unwrap! (map-get? cameras camera-id) ERR_CAMERA_NOT_FOUND))
  )
    (asserts! (get sharing-enabled camera-data) ERR_ACCESS_DENIED)
    (asserts! (or (is-eq (get owner camera-data) tx-sender) (is-eq tx-sender CONTRACT_OWNER)) ERR_UNAUTHORIZED)
    
    (map-set evidence-chain footage-hash {
      original-camera: camera-id,
      chain-of-custody: chain-of-custody,
      verification-signatures: (list),
      creation-timestamp: stacks-block-height,
      last-access: stacks-block-height,
      integrity-verified: false,
      court-admissible: false
    })
    
    (ok true)
  )
)

;; Revoke camera sharing permissions
(define-public (revoke-sharing-permission (camera-id uint))
  (let (
    (camera-data (unwrap! (map-get? cameras camera-id) ERR_CAMERA_NOT_FOUND))
  )
    (asserts! (is-eq (get owner camera-data) tx-sender) ERR_UNAUTHORIZED)
    
    (map-set cameras camera-id (merge camera-data {
      sharing-enabled: false,
      authorized-viewers: (list)
    }))
    
    (ok true)
  )
)

;; Update camera privacy settings
(define-public (update-privacy-settings
  (camera-id uint)
  (new-privacy-level uint)
  (sharing-enabled bool)
  (emergency-access bool))
  (let (
    (camera-data (unwrap! (map-get? cameras camera-id) ERR_CAMERA_NOT_FOUND))
  )
    (asserts! (is-eq (get owner camera-data) tx-sender) ERR_UNAUTHORIZED)
    (asserts! (<= new-privacy-level u5) ERR_INVALID_PERMISSIONS)
    
    (map-set cameras camera-id (merge camera-data {
      privacy-level: new-privacy-level,
      sharing-enabled: sharing-enabled,
      emergency-access: emergency-access,
      last-maintenance: stacks-block-height
    }))
    
    (ok true)
  )
)

;; read only functions

;; Get camera information
(define-read-only (get-camera-info (camera-id uint))
  (map-get? cameras camera-id)
)

;; Get footage request information
(define-read-only (get-footage-request (request-id uint))
  (map-get? footage-requests request-id)
)

;; Check if user has permission to access camera
(define-read-only (check-camera-access (camera-id uint) (requester principal))
  (match (map-get? cameras camera-id)
    camera-data (or 
      (is-eq (get owner camera-data) requester)
      (is-some (index-of (get authorized-viewers camera-data) requester))
    )
    false
  )
)

;; Get privacy consent status
(define-read-only (get-privacy-consent (camera-owner principal) (footage-requester principal))
  (map-get? privacy-consents { camera-owner: camera-owner, footage-requester: footage-requester })
)

;; Get evidence chain information
(define-read-only (get-evidence-chain (evidence-hash (string-ascii 64)))
  (map-get? evidence-chain evidence-hash)
)

;; Get emergency authorization details
(define-read-only (get-emergency-authorization (emergency-id uint))
  (map-get? emergency-authorizations emergency-id)
)

;; Get community surveillance statistics
(define-read-only (get-surveillance-stats)
  {
    total-cameras: (var-get total-cameras),
    total-footage-requests: (var-get total-footage-requests),
    emergency-mode-active: (var-get emergency-mode-active),
    community-privacy-score: (var-get community-privacy-score)
  }
)

;; Check if footage request meets consent requirements
(define-read-only (check-consent-requirements (request-id uint))
  (match (map-get? footage-requests request-id)
    request-data (some {
      consents-received: (len (get consents-received request-data)),
      consents-required: (get consents-required request-data),
      consent-threshold-met: (>= (len (get consents-received request-data)) (get consents-required request-data)),
      status: (get status request-data)
    })
    none
  )
)

;; Validate evidence integrity
(define-read-only (validate-evidence-integrity (evidence-hash (string-ascii 64)))
  (match (map-get? evidence-chain evidence-hash)
    evidence-data (and 
      (get integrity-verified evidence-data)
      (> (len (get verification-signatures evidence-data)) u0)
      (< (- stacks-block-height (get creation-timestamp evidence-data)) FOOTAGE_RETENTION_PERIOD)
    )
    false
  )
)
