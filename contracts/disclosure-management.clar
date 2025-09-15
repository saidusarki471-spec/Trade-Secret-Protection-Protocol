;; title: disclosure-management
;; version: 1.0.0
;; summary: Selective disclosure system with NDA integration
;; description: Controlled access management for registered trade secrets with audit trail

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-NOT-FOUND (err u201))
(define-constant ERR-EXPIRED (err u202))
(define-constant ERR-INVALID-NDA (err u203))
(define-constant ERR-ACCESS-DENIED (err u204))
(define-constant ERR-ALREADY-DISCLOSED (err u205))
(define-constant ERR-INVALID-DURATION (err u206))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-DISCLOSURE-DURATION u52560) ;; ~1 year in blocks
(define-constant MIN-DISCLOSURE-DURATION u144) ;; ~1 day in blocks
(define-constant NDA-DEPOSIT u500000) ;; 0.5 STX in microSTX

;; NDA status constants
(define-constant NDA-PENDING "pending")
(define-constant NDA-ACTIVE "active")
(define-constant NDA-EXPIRED "expired")
(define-constant NDA-VIOLATED "violated")
(define-constant NDA-COMPLETED "completed")

;; Data structures
(define-map nda-agreements
  { nda-id: uint }
  {
    discloser: principal,
    recipient: principal,
    secret-id: uint,
    terms-hash: (buff 64),
    status: (string-ascii 16),
    created-at: uint,
    effective-from: uint,
    expires-at: uint,
    deposit-amount: uint,
    violation-penalty: uint
  }
)

(define-map disclosure-records
  { disclosure-id: uint }
  {
    nda-id: uint,
    secret-id: uint,
    discloser: principal,
    recipient: principal,
    disclosed-at: uint,
    access-granted: bool,
    access-level: uint,
    conditions: (string-ascii 256),
    witness: (optional principal)
  }
)

(define-map access-logs
  { log-id: uint }
  {
    disclosure-id: uint,
    accessor: principal,
    accessed-at: uint,
    action: (string-ascii 32),
    ip-hash: (optional (buff 32)),
    metadata: (string-ascii 128)
  }
)

(define-map recipient-agreements
  { recipient: principal }
  { nda-ids: (list 50 uint), count: uint }
)

(define-map discloser-agreements
  { discloser: principal }
  { nda-ids: (list 100 uint), count: uint }
)

(define-map violation-reports
  { violation-id: uint }
  {
    nda-id: uint,
    reporter: principal,
    reported-at: uint,
    violation-type: (string-ascii 32),
    evidence-hash: (buff 64),
    status: (string-ascii 16),
    penalty-applied: uint
  }
)

;; Contract state
(define-data-var next-nda-id uint u1)
(define-data-var next-disclosure-id uint u1)
(define-data-var next-log-id uint u1)
(define-data-var next-violation-id uint u1)
(define-data-var total-agreements uint u0)
(define-data-var total-disclosures uint u0)
(define-data-var contract-paused bool false)

;; Private helper functions
(define-private (increment-nda-id)
  (let ((current-id (var-get next-nda-id)))
    (var-set next-nda-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-disclosure-id)
  (let ((current-id (var-get next-disclosure-id)))
    (var-set next-disclosure-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-log-id)
  (let ((current-id (var-get next-log-id)))
    (var-set next-log-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-violation-id)
  (let ((current-id (var-get next-violation-id)))
    (var-set next-violation-id (+ current-id u1))
    current-id
  )
)

(define-private (is-contract-owner (user principal))
  (is-eq user CONTRACT-OWNER)
)

(define-private (is-nda-party (nda-id uint) (user principal))
  (match (map-get? nda-agreements { nda-id: nda-id })
    nda-data (or 
               (is-eq (get discloser nda-data) user)
               (is-eq (get recipient nda-data) user))
    false
  )
)

(define-private (is-valid-duration (duration uint))
  (and 
    (>= duration MIN-DISCLOSURE-DURATION)
    (<= duration MAX-DISCLOSURE-DURATION)
  )
)

(define-private (add-nda-to-recipient (recipient principal) (nda-id uint))
  (let (
    (current-data (default-to { nda-ids: (list), count: u0 } 
                    (map-get? recipient-agreements { recipient: recipient })))
  )
    (map-set recipient-agreements
      { recipient: recipient }
      {
        nda-ids: (unwrap! (as-max-len? 
                    (append (get nda-ids current-data) nda-id) u50) ERR-NOT-AUTHORIZED),
        count: (+ (get count current-data) u1)
      }
    )
    (ok true)
  )
)

(define-private (add-nda-to-discloser (discloser principal) (nda-id uint))
  (let (
    (current-data (default-to { nda-ids: (list), count: u0 } 
                    (map-get? discloser-agreements { discloser: discloser })))
  )
    (map-set discloser-agreements
      { discloser: discloser }
      {
        nda-ids: (unwrap! (as-max-len? 
                    (append (get nda-ids current-data) nda-id) u100) ERR-NOT-AUTHORIZED),
        count: (+ (get count current-data) u1)
      }
    )
    (ok true)
  )
)

(define-private (log-access 
  (disclosure-id uint)
  (action (string-ascii 32))
  (metadata (string-ascii 128))
)
  (let ((log-id (increment-log-id)))
    (map-set access-logs
      { log-id: log-id }
      {
        disclosure-id: disclosure-id,
        accessor: tx-sender,
        accessed-at: stacks-block-height,
        action: action,
        ip-hash: none,
        metadata: metadata
      }
    )
    log-id
  )
)

;; Read-only functions
(define-read-only (get-nda-agreement (nda-id uint))
  (map-get? nda-agreements { nda-id: nda-id })
)

(define-read-only (get-disclosure-record (disclosure-id uint))
  (map-get? disclosure-records { disclosure-id: disclosure-id })
)

(define-read-only (get-access-log (log-id uint))
  (map-get? access-logs { log-id: log-id })
)

(define-read-only (get-recipient-agreements (recipient principal))
  (map-get? recipient-agreements { recipient: recipient })
)

(define-read-only (get-discloser-agreements (discloser principal))
  (map-get? discloser-agreements { discloser: discloser })
)

(define-read-only (get-violation-report (violation-id uint))
  (map-get? violation-reports { violation-id: violation-id })
)

(define-read-only (is-nda-active (nda-id uint))
  (match (get-nda-agreement nda-id)
    nda-data (and 
               (is-eq (get status nda-data) NDA-ACTIVE)
               (> (get expires-at nda-data) stacks-block-height))
    false
  )
)

(define-read-only (get-total-agreements)
  (var-get total-agreements)
)

(define-read-only (get-total-disclosures)
  (var-get total-disclosures)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

;; Public functions
(define-public (create-nda-agreement
  (recipient principal)
  (secret-id uint)
  (terms-hash (buff 64))
  (duration uint)
  (violation-penalty uint)
)
  (let (
    (nda-id (increment-nda-id))
    (effective-from (+ stacks-block-height u1))
    (expires-at (+ effective-from duration))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-duration duration) ERR-INVALID-DURATION)
    (asserts! (not (is-eq tx-sender recipient)) ERR-NOT-AUTHORIZED)
    
    ;; Recipient must deposit NDA security
    (try! (stx-transfer? NDA-DEPOSIT recipient (as-contract tx-sender)))
    
    ;; Create NDA agreement
    (map-set nda-agreements
      { nda-id: nda-id }
      {
        discloser: tx-sender,
        recipient: recipient,
        secret-id: secret-id,
        terms-hash: terms-hash,
        status: NDA-PENDING,
        created-at: stacks-block-height,
        effective-from: effective-from,
        expires-at: expires-at,
        deposit-amount: NDA-DEPOSIT,
        violation-penalty: violation-penalty
      }
    )
    
    ;; Add to tracking maps
    (try! (add-nda-to-recipient recipient nda-id))
    (try! (add-nda-to-discloser tx-sender nda-id))
    
    ;; Update contract state
    (var-set total-agreements (+ (var-get total-agreements) u1))
    
    (ok nda-id)
  )
)

(define-public (accept-nda-agreement (nda-id uint))
  (let (
    (nda-data (unwrap! (get-nda-agreement nda-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get recipient nda-data)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status nda-data) NDA-PENDING) ERR-NOT-AUTHORIZED)
    
    ;; Update NDA status to active
    (map-set nda-agreements
      { nda-id: nda-id }
      (merge nda-data { status: NDA-ACTIVE })
    )
    
    (ok true)
  )
)

(define-public (create-disclosure
  (nda-id uint)
  (access-level uint)
  (conditions (string-ascii 256))
  (witness (optional principal))
)
  (let (
    (disclosure-id (increment-disclosure-id))
    (nda-data (unwrap! (get-nda-agreement nda-id) ERR-NOT-FOUND))
  )
    (asserts! (is-nda-active nda-id) ERR-EXPIRED)
    (asserts! (is-eq tx-sender (get discloser nda-data)) ERR-NOT-AUTHORIZED)
    (asserts! (<= access-level u3) ERR-NOT-AUTHORIZED)
    
    ;; Create disclosure record
    (map-set disclosure-records
      { disclosure-id: disclosure-id }
      {
        nda-id: nda-id,
        secret-id: (get secret-id nda-data),
        discloser: tx-sender,
        recipient: (get recipient nda-data),
        disclosed-at: stacks-block-height,
        access-granted: true,
        access-level: access-level,
        conditions: conditions,
        witness: witness
      }
    )
    
    ;; Log the disclosure
    (log-access disclosure-id "disclosure" "Trade secret disclosed")
    
    ;; Update contract state
    (var-set total-disclosures (+ (var-get total-disclosures) u1))
    
    (ok disclosure-id)
  )
)

(define-public (revoke-disclosure (disclosure-id uint))
  (let (
    (disclosure-data (unwrap! (get-disclosure-record disclosure-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get discloser disclosure-data)) ERR-NOT-AUTHORIZED)
    (asserts! (get access-granted disclosure-data) ERR-NOT-AUTHORIZED)
    
    ;; Revoke access
    (map-set disclosure-records
      { disclosure-id: disclosure-id }
      (merge disclosure-data { access-granted: false })
    )
    
    ;; Log the revocation
    (log-access disclosure-id "revocation" "Access revoked by discloser")
    
    (ok true)
  )
)

(define-public (report-violation
  (nda-id uint)
  (violation-type (string-ascii 32))
  (evidence-hash (buff 64))
)
  (let (
    (violation-id (increment-violation-id))
    (nda-data (unwrap! (get-nda-agreement nda-id) ERR-NOT-FOUND))
  )
    (asserts! (is-nda-party nda-id tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Create violation report
    (map-set violation-reports
      { violation-id: violation-id }
      {
        nda-id: nda-id,
        reporter: tx-sender,
        reported-at: stacks-block-height,
        violation-type: violation-type,
        evidence-hash: evidence-hash,
        status: "pending",
        penalty-applied: u0
      }
    )
    
    (ok violation-id)
  )
)

(define-public (process-violation
  (violation-id uint)
  (penalty-amount uint)
  (new-status (string-ascii 16))
)
  (let (
    (violation-data (unwrap! (get-violation-report violation-id) ERR-NOT-FOUND))
    (nda-data (unwrap! (get-nda-agreement (get nda-id violation-data)) ERR-NOT-FOUND))
  )
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Update violation report
    (map-set violation-reports
      { violation-id: violation-id }
      (merge violation-data 
        { 
          status: new-status,
          penalty-applied: penalty-amount
        })
    )
    
    ;; If violation confirmed, update NDA status
    (if (is-eq new-status "confirmed")
      (map-set nda-agreements
        { nda-id: (get nda-id violation-data) }
        (merge nda-data { status: NDA-VIOLATED })
      )
      true
    )
    
    (ok true)
  )
)

;; Admin functions
(define-public (pause-contract)
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (var-set contract-paused false)
    (ok true)
  )
)
