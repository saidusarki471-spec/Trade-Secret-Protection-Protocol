;; title: confidential-registry
;; version: 1.0.0
;; summary: Encrypted trade secret registration with hash-based proof of existence
;; description: Secure system for registering and managing confidential business information

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-EXISTS (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-HASH (err u103))
(define-constant ERR-ACCESS-DENIED (err u104))
(define-constant ERR-EXPIRED (err u105))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-HASH-LENGTH u64)
(define-constant MIN-HASH-LENGTH u32)
(define-constant REGISTRATION-FEE u1000000) ;; 1 STX in microSTX

;; Data structures
(define-map trade-secrets
  { secret-id: uint }
  {
    owner: principal,
    content-hash: (buff 64),
    metadata-hash: (buff 64),
    timestamp: uint,
    category: (string-ascii 32),
    status: (string-ascii 16),
    access-level: uint,
    expiry-block: uint,
    verification-count: uint
  }
)

(define-map secret-permissions
  { secret-id: uint, accessor: principal }
  {
    granted-at: uint,
    expires-at: uint,
    access-type: (string-ascii 16),
    granted-by: principal
  }
)

(define-map owner-secrets
  { owner: principal }
  { secret-ids: (list 100 uint), count: uint }
)

(define-map secret-verification
  { secret-id: uint }
  {
    hash-algorithm: (string-ascii 16),
    salt: (buff 32),
    verification-hash: (buff 64),
    witness-count: uint
  }
)

;; Contract state
(define-data-var next-secret-id uint u1)
(define-data-var total-registrations uint u0)
(define-data-var contract-paused bool false)

;; Private helper functions
(define-private (is-valid-hash (hash (buff 64)))
  (and 
    (>= (len hash) MIN-HASH-LENGTH)
    (<= (len hash) MAX-HASH-LENGTH)
  )
)

(define-private (is-contract-owner (user principal))
  (is-eq user CONTRACT-OWNER)
)

(define-private (is-secret-owner (secret-id uint) (user principal))
  (match (map-get? trade-secrets { secret-id: secret-id })
    secret-data (is-eq (get owner secret-data) user)
    false
  )
)

(define-private (increment-secret-id)
  (let ((current-id (var-get next-secret-id)))
    (var-set next-secret-id (+ current-id u1))
    current-id
  )
)

(define-private (add-secret-to-owner (owner principal) (secret-id uint))
  (let (
    (current-data (default-to { secret-ids: (list), count: u0 } 
                    (map-get? owner-secrets { owner: owner })))
  )
    (map-set owner-secrets
      { owner: owner }
      {
        secret-ids: (unwrap! (as-max-len? 
                      (append (get secret-ids current-data) secret-id) u100) ERR-NOT-AUTHORIZED),
        count: (+ (get count current-data) u1)
      }
    )
    (ok true)
  )
)

(define-private (calculate-fee (category (string-ascii 32)))
  (if (is-eq category "high-priority")
    (* REGISTRATION-FEE u2)
    REGISTRATION-FEE
  )
)

;; Read-only functions
(define-read-only (get-secret-info (secret-id uint))
  (map-get? trade-secrets { secret-id: secret-id })
)

(define-read-only (get-owner-secrets (owner principal))
  (map-get? owner-secrets { owner: owner })
)

(define-read-only (get-secret-permission (secret-id uint) (accessor principal))
  (map-get? secret-permissions { secret-id: secret-id, accessor: accessor })
)

(define-read-only (get-total-registrations)
  (var-get total-registrations)
)

(define-read-only (get-next-secret-id)
  (var-get next-secret-id)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (verify-secret-hash (secret-id uint) (provided-hash (buff 64)))
  (match (map-get? trade-secrets { secret-id: secret-id })
    secret-data (is-eq (get content-hash secret-data) provided-hash)
    false
  )
)

;; Public functions
(define-public (register-trade-secret 
  (content-hash (buff 64))
  (metadata-hash (buff 64))
  (category (string-ascii 32))
  (access-level uint)
  (expiry-blocks uint)
)
  (let (
    (secret-id (increment-secret-id))
    (registration-fee (calculate-fee category))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-hash content-hash) ERR-INVALID-HASH)
    (asserts! (is-valid-hash metadata-hash) ERR-INVALID-HASH)
    (asserts! (<= access-level u3) ERR-NOT-AUTHORIZED)
    
    ;; Transfer registration fee
    (try! (stx-transfer? registration-fee tx-sender CONTRACT-OWNER))
    
    ;; Register the trade secret
    (map-set trade-secrets
      { secret-id: secret-id }
      {
        owner: tx-sender,
        content-hash: content-hash,
        metadata-hash: metadata-hash,
        timestamp: stacks-block-height,
        category: category,
        status: "active",
        access-level: access-level,
        expiry-block: (+ stacks-block-height expiry-blocks),
        verification-count: u0
      }
    )
    
    ;; Add to owner's secret list
    (try! (add-secret-to-owner tx-sender secret-id))
    
    ;; Update contract state
    (var-set total-registrations (+ (var-get total-registrations) u1))
    
    (ok secret-id)
  )
)

(define-public (grant-access 
  (secret-id uint)
  (accessor principal)
  (access-duration uint)
  (access-type (string-ascii 16))
)
  (begin
    (asserts! (is-secret-owner secret-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (get-secret-info secret-id)) ERR-NOT-FOUND)
    
    (map-set secret-permissions
      { secret-id: secret-id, accessor: accessor }
      {
        granted-at: stacks-block-height,
        expires-at: (+ stacks-block-height access-duration),
        access-type: access-type,
        granted-by: tx-sender
      }
    )
    
    (ok true)
  )
)

(define-public (revoke-access (secret-id uint) (accessor principal))
  (begin
    (asserts! (is-secret-owner secret-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-delete secret-permissions { secret-id: secret-id, accessor: accessor })
    
    (ok true)
  )
)

(define-public (update-secret-status 
  (secret-id uint)
  (new-status (string-ascii 16))
)
  (let (
    (secret-data (unwrap! (get-secret-info secret-id) ERR-NOT-FOUND))
  )
    (asserts! (is-secret-owner secret-id tx-sender) ERR-NOT-AUTHORIZED)
    
    (map-set trade-secrets
      { secret-id: secret-id }
      (merge secret-data { status: new-status })
    )
    
    (ok true)
  )
)

(define-public (add-verification 
  (secret-id uint)
  (hash-algorithm (string-ascii 16))
  (salt (buff 32))
  (verification-hash (buff 64))
)
  (begin
    (asserts! (is-secret-owner secret-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (get-secret-info secret-id)) ERR-NOT-FOUND)
    
    (map-set secret-verification
      { secret-id: secret-id }
      {
        hash-algorithm: hash-algorithm,
        salt: salt,
        verification-hash: verification-hash,
        witness-count: u1
      }
    )
    
    ;; Update verification count in main record
    (let (
      (secret-data (unwrap! (get-secret-info secret-id) ERR-NOT-FOUND))
    )
      (map-set trade-secrets
        { secret-id: secret-id }
        (merge secret-data 
          { verification-count: (+ (get verification-count secret-data) u1) })
      )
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
