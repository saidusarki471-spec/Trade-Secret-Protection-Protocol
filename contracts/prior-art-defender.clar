;; title: prior-art-defender
;; version: 1.0.0
;; summary: Automated prior art claims for patent defense purposes
;; description: Defense mechanism against patent challenges with chronological proof

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-NOT-FOUND (err u301))
(define-constant ERR-ALREADY-EXISTS (err u302))
(define-constant ERR-INVALID-CLAIM (err u303))
(define-constant ERR-INSUFFICIENT-EVIDENCE (err u304))
(define-constant ERR-CLAIM-EXPIRED (err u305))
(define-constant ERR-INVALID-TIMESTAMP (err u306))

;; Contract constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant CLAIM-FEE u2000000) ;; 2 STX in microSTX
(define-constant MIN-EVIDENCE-COUNT u3)
(define-constant MAX-CLAIM-DURATION u262800) ;; ~5 years in blocks
(define-constant CHALLENGE-WINDOW u1440) ;; ~10 days in blocks

;; Claim status constants
(define-constant CLAIM-PENDING "pending")
(define-constant CLAIM-ACTIVE "active")
(define-constant CLAIM-CHALLENGED "challenged")
(define-constant CLAIM-VALIDATED "validated")
(define-constant CLAIM-REJECTED "rejected")

;; Data structures
(define-map prior-art-claims
  { claim-id: uint }
  {
    claimant: principal,
    invention-hash: (buff 64),
    description: (string-ascii 256),
    creation-timestamp: uint,
    filed-at: uint,
    status: (string-ascii 16),
    evidence-count: uint,
    challenge-count: uint,
    validation-score: uint,
    expires-at: uint,
    category: (string-ascii 32)
  }
)

(define-map claim-evidence
  { evidence-id: uint }
  {
    claim-id: uint,
    submitter: principal,
    evidence-hash: (buff 64),
    evidence-type: (string-ascii 32),
    submitted-at: uint,
    verification-status: (string-ascii 16),
    witness-count: uint,
    metadata: (string-ascii 256)
  }
)

(define-map patent-challenges
  { challenge-id: uint }
  {
    claim-id: uint,
    challenger: principal,
    patent-number: (string-ascii 64),
    challenge-type: (string-ascii 32),
    challenged-at: uint,
    status: (string-ascii 16),
    evidence-hash: (buff 64),
    response-deadline: uint,
    outcome: (string-ascii 16)
  }
)

(define-map invention-timeline
  { timeline-id: uint }
  {
    claim-id: uint,
    milestone: (string-ascii 64),
    timestamp: uint,
    evidence-hash: (buff 64),
    witness: (optional principal),
    verified: bool
  }
)

(define-map claimant-claims
  { claimant: principal }
  { claim-ids: (list 100 uint), count: uint }
)

(define-map validation-witnesses
  { witness-id: uint }
  {
    claim-id: uint,
    witness: principal,
    validation-hash: (buff 64),
    witnessed-at: uint,
    reputation-score: uint,
    verification-type: (string-ascii 32)
  }
)

;; Contract state
(define-data-var next-claim-id uint u1)
(define-data-var next-evidence-id uint u1)
(define-data-var next-challenge-id uint u1)
(define-data-var next-timeline-id uint u1)
(define-data-var next-witness-id uint u1)
(define-data-var total-claims uint u0)
(define-data-var total-challenges uint u0)
(define-data-var contract-paused bool false)

;; Private helper functions
(define-private (increment-claim-id)
  (let ((current-id (var-get next-claim-id)))
    (var-set next-claim-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-evidence-id)
  (let ((current-id (var-get next-evidence-id)))
    (var-set next-evidence-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-challenge-id)
  (let ((current-id (var-get next-challenge-id)))
    (var-set next-challenge-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-timeline-id)
  (let ((current-id (var-get next-timeline-id)))
    (var-set next-timeline-id (+ current-id u1))
    current-id
  )
)

(define-private (increment-witness-id)
  (let ((current-id (var-get next-witness-id)))
    (var-set next-witness-id (+ current-id u1))
    current-id
  )
)

(define-private (is-contract-owner (user principal))
  (is-eq user CONTRACT-OWNER)
)

(define-private (is-claim-owner (claim-id uint) (user principal))
  (match (map-get? prior-art-claims { claim-id: claim-id })
    claim-data (is-eq (get claimant claim-data) user)
    false
  )
)

(define-private (is-valid-timestamp (timestamp uint))
  (and 
    (<= timestamp stacks-block-height)
    (> timestamp u0)
  )
)

(define-private (add-claim-to-claimant (claimant principal) (claim-id uint))
  (let (
    (current-data (default-to { claim-ids: (list), count: u0 } 
                    (map-get? claimant-claims { claimant: claimant })))
  )
    (map-set claimant-claims
      { claimant: claimant }
      {
        claim-ids: (unwrap! (as-max-len? 
                      (append (get claim-ids current-data) claim-id) u100) ERR-NOT-AUTHORIZED),
        count: (+ (get count current-data) u1)
      }
    )
    (ok true)
  )
)

(define-private (calculate-validation-score (claim-id uint))
  (let (
    (claim-data (unwrap! (map-get? prior-art-claims { claim-id: claim-id }) ERR-NOT-FOUND))
    (evidence-count (get evidence-count claim-data))
    (challenge-count (get challenge-count claim-data))
  )
    ;; Simple scoring algorithm: evidence adds points, challenges subtract
    (if (> evidence-count challenge-count)
      (+ (* evidence-count u10) u50)
      (if (is-eq evidence-count challenge-count)
        u50
        (- u50 (* (- challenge-count evidence-count) u15))
      )
    )
  )
)

;; Read-only functions
(define-read-only (get-prior-art-claim (claim-id uint))
  (map-get? prior-art-claims { claim-id: claim-id })
)

(define-read-only (get-claim-evidence (evidence-id uint))
  (map-get? claim-evidence { evidence-id: evidence-id })
)

(define-read-only (get-patent-challenge (challenge-id uint))
  (map-get? patent-challenges { challenge-id: challenge-id })
)

(define-read-only (get-invention-timeline (timeline-id uint))
  (map-get? invention-timeline { timeline-id: timeline-id })
)

(define-read-only (get-claimant-claims (claimant principal))
  (map-get? claimant-claims { claimant: claimant })
)

(define-read-only (get-validation-witness (witness-id uint))
  (map-get? validation-witnesses { witness-id: witness-id })
)

(define-read-only (get-total-claims)
  (var-get total-claims)
)

(define-read-only (get-total-challenges)
  (var-get total-challenges)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (verify-prior-art 
  (claim-id uint) 
  (invention-hash (buff 64))
  (timestamp uint)
)
  (match (get-prior-art-claim claim-id)
    claim-data (and 
                 (is-eq (get invention-hash claim-data) invention-hash)
                 (>= (get creation-timestamp claim-data) timestamp)
                 (is-eq (get status claim-data) CLAIM-VALIDATED))
    false
  )
)

;; Public functions
(define-public (file-prior-art-claim
  (invention-hash (buff 64))
  (description (string-ascii 256))
  (creation-timestamp uint)
  (category (string-ascii 32))
  (duration uint)
)
  (let (
    (claim-id (increment-claim-id))
    (expires-at (+ stacks-block-height duration))
  )
    (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (is-valid-timestamp creation-timestamp) ERR-INVALID-TIMESTAMP)
    (asserts! (<= duration MAX-CLAIM-DURATION) ERR-INVALID-CLAIM)
    
    ;; Transfer claim filing fee
    (try! (stx-transfer? CLAIM-FEE tx-sender CONTRACT-OWNER))
    
    ;; File the prior art claim
    (map-set prior-art-claims
      { claim-id: claim-id }
      {
        claimant: tx-sender,
        invention-hash: invention-hash,
        description: description,
        creation-timestamp: creation-timestamp,
        filed-at: stacks-block-height,
        status: CLAIM-PENDING,
        evidence-count: u0,
        challenge-count: u0,
        validation-score: u0,
        expires-at: expires-at,
        category: category
      }
    )
    
    ;; Add to claimant's claim list
    (try! (add-claim-to-claimant tx-sender claim-id))
    
    ;; Update contract state
    (var-set total-claims (+ (var-get total-claims) u1))
    
    (ok claim-id)
  )
)

(define-public (submit-evidence
  (claim-id uint)
  (evidence-hash (buff 64))
  (evidence-type (string-ascii 32))
  (metadata (string-ascii 256))
)
  (let (
    (evidence-id (increment-evidence-id))
    (claim-data (unwrap! (get-prior-art-claim claim-id) ERR-NOT-FOUND))
  )
    (asserts! (is-claim-owner claim-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status claim-data) CLAIM-PENDING) ERR-INVALID-CLAIM)
    
    ;; Submit evidence
    (map-set claim-evidence
      { evidence-id: evidence-id }
      {
        claim-id: claim-id,
        submitter: tx-sender,
        evidence-hash: evidence-hash,
        evidence-type: evidence-type,
        submitted-at: stacks-block-height,
        verification-status: "pending",
        witness-count: u0,
        metadata: metadata
      }
    )
    
    ;; Update evidence count in claim
    (map-set prior-art-claims
      { claim-id: claim-id }
      (merge claim-data 
        { evidence-count: (+ (get evidence-count claim-data) u1) })
    )
    
    (ok evidence-id)
  )
)

(define-public (add-timeline-milestone
  (claim-id uint)
  (milestone (string-ascii 64))
  (timestamp uint)
  (evidence-hash (buff 64))
  (witness (optional principal))
)
  (let (
    (timeline-id (increment-timeline-id))
  )
    (asserts! (is-claim-owner claim-id tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (get-prior-art-claim claim-id)) ERR-NOT-FOUND)
    (asserts! (is-valid-timestamp timestamp) ERR-INVALID-TIMESTAMP)
    
    ;; Add timeline milestone
    (map-set invention-timeline
      { timeline-id: timeline-id }
      {
        claim-id: claim-id,
        milestone: milestone,
        timestamp: timestamp,
        evidence-hash: evidence-hash,
        witness: witness,
        verified: false
      }
    )
    
    (ok timeline-id)
  )
)

(define-public (challenge-patent
  (claim-id uint)
  (patent-number (string-ascii 64))
  (challenge-type (string-ascii 32))
  (evidence-hash (buff 64))
)
  (let (
    (challenge-id (increment-challenge-id))
    (claim-data (unwrap! (get-prior-art-claim claim-id) ERR-NOT-FOUND))
    (response-deadline (+ stacks-block-height CHALLENGE-WINDOW))
  )
    (asserts! (is-eq (get status claim-data) CLAIM-ACTIVE) ERR-INVALID-CLAIM)
    
    ;; File patent challenge
    (map-set patent-challenges
      { challenge-id: challenge-id }
      {
        claim-id: claim-id,
        challenger: tx-sender,
        patent-number: patent-number,
        challenge-type: challenge-type,
        challenged-at: stacks-block-height,
        status: "active",
        evidence-hash: evidence-hash,
        response-deadline: response-deadline,
        outcome: "pending"
      }
    )
    
    ;; Update claim status and challenge count
    (map-set prior-art-claims
      { claim-id: claim-id }
      (merge claim-data 
        { 
          status: CLAIM-CHALLENGED,
          challenge-count: (+ (get challenge-count claim-data) u1)
        })
    )
    
    ;; Update contract state
    (var-set total-challenges (+ (var-get total-challenges) u1))
    
    (ok challenge-id)
  )
)

(define-public (validate-claim (claim-id uint))
  (let (
    (claim-data (unwrap! (get-prior-art-claim claim-id) ERR-NOT-FOUND))
    (validation-score (calculate-validation-score claim-id))
  )
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (>= (get evidence-count claim-data) MIN-EVIDENCE-COUNT) ERR-INSUFFICIENT-EVIDENCE)
    
    ;; Update claim with validation
    (map-set prior-art-claims
      { claim-id: claim-id }
      (merge claim-data 
        { 
          status: CLAIM-VALIDATED,
          validation-score: validation-score
        })
    )
    
    (ok validation-score)
  )
)

(define-public (add-witness-validation
  (claim-id uint)
  (validation-hash (buff 64))
  (verification-type (string-ascii 32))
  (reputation-score uint)
)
  (let (
    (witness-id (increment-witness-id))
  )
    (asserts! (is-some (get-prior-art-claim claim-id)) ERR-NOT-FOUND)
    
    ;; Add witness validation
    (map-set validation-witnesses
      { witness-id: witness-id }
      {
        claim-id: claim-id,
        witness: tx-sender,
        validation-hash: validation-hash,
        witnessed-at: stacks-block-height,
        reputation-score: reputation-score,
        verification-type: verification-type
      }
    )
    
    (ok witness-id)
  )
)

(define-public (resolve-challenge
  (challenge-id uint)
  (outcome (string-ascii 16))
)
  (let (
    (challenge-data (unwrap! (get-patent-challenge challenge-id) ERR-NOT-FOUND))
    (claim-data (unwrap! (get-prior-art-claim (get claim-id challenge-data)) ERR-NOT-FOUND))
  )
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status challenge-data) "active") ERR-INVALID-CLAIM)
    
    ;; Update challenge outcome
    (map-set patent-challenges
      { challenge-id: challenge-id }
      (merge challenge-data 
        { 
          status: "resolved",
          outcome: outcome
        })
    )
    
    ;; Update claim status based on outcome
    (let (
      (new-claim-status 
        (if (is-eq outcome "successful")
          CLAIM-VALIDATED
          CLAIM-ACTIVE
        )
      )
    )
      (map-set prior-art-claims
        { claim-id: (get claim-id challenge-data) }
        (merge claim-data { status: new-claim-status })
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
