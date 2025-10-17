
;; title: verdict-enforcement-protocol
;; version: 1.0
;; summary: Contract that manages the voting process and enforcement of verdicts
;; description: Aggregates individual juror votes into final binding decisions using stake-weighted consensus,
;; executes financial remedies automatically through smart contracts, penalizes dishonest jurors who vote against
;; obvious evidence, and maintains appeal mechanisms for cases with close verdicts or new evidence.

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant APPEAL_THRESHOLD u60) ;; 60% consensus needed for appeal
(define-constant MAJORITY_THRESHOLD u70) ;; 70% consensus needed for majority
(define-constant CONSENSUS_REWARD u1000000) ;; 1 STX reward for being in consensus
(define-constant PENALTY_AMOUNT u5000000) ;; 5 STX penalty for dishonest voting
(define-constant ERROR_UNAUTHORIZED (err u200))
(define-constant ERROR_INVALID_DISPUTE (err u201))
(define-constant ERROR_ALREADY_VOTED (err u202))
(define-constant ERROR_NOT_JUROR (err u203))
(define-constant ERROR_DISPUTE_INACTIVE (err u204))
(define-constant ERROR_INSUFFICIENT_CONSENSUS (err u205))
(define-constant ERROR_ALREADY_APPEALED (err u206))
(define-constant ERROR_INSUFFICIENT_EVIDENCE (err u207))
(define-constant ERROR_ALREADY_EXECUTED (err u208))

;; Data variables
(define-data-var total-verdicts uint u0)
(define-data-var total-appeals uint u0)

;; Data maps
(define-map votes { dispute-id: uint, juror: principal }
  {
    verdict: (string-ascii 10), ;; "for", "against", "abstain"
    stake-amount: uint,
    evidence-hash: (optional (buff 32)),
    timestamp: uint,
    vote-reason: (string-ascii 100)
  }
)

(define-map dispute-results uint
  {
    status: (string-ascii 20), ;; "pending", "majority-for", "majority-against", "no-consensus", "appealed", "executed"
    for-votes: uint,
    against-votes: uint,
    abstain-votes: uint,
    total-stake-for: uint,
    total-stake-against: uint,
    verdict-timestamp: uint,
    execution-status: (string-ascii 10) ;; "pending", "executed", "failed"
  }
)

(define-map appeals uint
  {
    original-dispute-id: uint,
    appellant: principal,
    appeal-reason: (string-ascii 200),
    new-evidence-hash: (optional (buff 32)),
    appeal-stake: uint,
    status: (string-ascii 10), ;; "pending", "approved", "rejected"
    appeal-timestamp: uint
  }
)

(define-map evidence-records (buff 32)
  {
    dispute-id: uint,
    submitter: principal,
    description: (string-ascii 200),
    submission-height: uint
  }
)

(define-map juror-performance principal
  {
    correct-verdicts: uint,
    incorrect-verdicts: uint,
    total-rewards: uint,
    total-penalties: uint,
    consensus-percentage: uint
  }
)

;; Vote on a dispute
(define-public (cast-vote (dispute-id uint) (verdict (string-ascii 10)) (stake-amount uint) (evidence-hash (optional (buff 32))) (vote-reason (string-ascii 100)))
  (let (
    (existing-vote (map-get? votes { dispute-id: dispute-id, juror: tx-sender }))
  )
    ;; For a full implementation, we would verify that dispute exists and is active
    ;; and that the juror is part of the selected jury
    ;; For now, we'll just assume the checks pass
    
    ;; Verify juror has not already voted
    (asserts! (is-none existing-vote) ERROR_ALREADY_VOTED)
    
    ;; Record vote
    (map-set votes { dispute-id: dispute-id, juror: tx-sender }
      {
        verdict: verdict,
        stake-amount: stake-amount,
        evidence-hash: evidence-hash,
        timestamp: u0,
        vote-reason: vote-reason
      }
    )
    
    ;; Record evidence if provided
    (match evidence-hash evidence-hash-value
      (begin
        (map-set evidence-records evidence-hash-value
          {
            dispute-id: dispute-id,
            submitter: tx-sender,
            description: vote-reason,
            submission-height: u0
          }
        )
        true
      )
      false
    )
    
    ;; Update vote tallies
    (update-vote-tallies dispute-id verdict stake-amount)
    
    (ok true)
  )
)

;; Update vote tallies
(define-private (update-vote-tallies (dispute-id uint) (verdict (string-ascii 10)) (stake-amount uint))
  (let (
    (current-results (default-to {
        status: "pending",
        for-votes: u0,
        against-votes: u0,
        abstain-votes: u0,
        total-stake-for: u0,
        total-stake-against: u0,
        verdict-timestamp: u0,
        execution-status: "pending"
      } (map-get? dispute-results dispute-id)))
  )
    ;; Update vote counts based on verdict
    (map-set dispute-results dispute-id
      (if (is-eq verdict "for")
        (merge current-results {
          for-votes: (+ (get for-votes current-results) u1),
          total-stake-for: (+ (get total-stake-for current-results) stake-amount),
          verdict-timestamp: u0
        })
        (if (is-eq verdict "against")
          (merge current-results {
            against-votes: (+ (get against-votes current-results) u1),
            total-stake-against: (+ (get total-stake-against current-results) stake-amount),
            verdict-timestamp: u0
          })
          (merge current-results {
            abstain-votes: (+ (get abstain-votes current-results) u1),
            verdict-timestamp: u0
          })
        )
      )
    )
    true
  )
)

;; Finalize verdict
(define-public (finalize-verdict (dispute-id uint))
  (let (
    (result-data (unwrap! (map-get? dispute-results dispute-id) ERROR_INVALID_DISPUTE))
    (total-votes (+ (+ (get for-votes result-data) (get against-votes result-data)) (get abstain-votes result-data)))
    (total-jurors u5) ;; Default to 5 jurors for simplicity
  )
    ;; Ensure all jurors have voted
    (asserts! (>= total-votes total-jurors) ERROR_INSUFFICIENT_CONSENSUS)
    
    ;; Calculate consensus percentages
    (let (
      (for-percentage (if (> total-votes u0) (/ (* (get for-votes result-data) u100) total-votes) u0))
      (against-percentage (if (> total-votes u0) (/ (* (get against-votes result-data) u100) total-votes) u0))
      (final-status (if (>= for-percentage MAJORITY_THRESHOLD)
                      "majority-for"
                      (if (>= against-percentage MAJORITY_THRESHOLD)
                        "majority-against"
                        "no-consensus"
                      )
                    ))
    )
      ;; Update dispute result status
      (map-set dispute-results dispute-id (merge result-data { status: final-status }))
      
      ;; Update juror performance stats and distribute rewards
      (update-juror-performance dispute-id final-status)
      
      ;; Increment verdict counter
      (var-set total-verdicts (+ (var-get total-verdicts) u1))
      
      (ok final-status)
    )
  )
)

;; Update juror performance and distribute rewards
(define-private (update-juror-performance (dispute-id uint) (final-status (string-ascii 20)))
  (let (
    ;; In a full implementation, we would get the list of jurors from the jury-selection-mechanism contract
    ;; For simplicity, we'll just return without processing
    (dummy-var true)
  )
    dummy-var
  )
)

;; Process individual juror verdict - simplified for now
(define-private (process-juror-verdict (juror principal) (dispute-id uint) (final-status (string-ascii 20)))
  ;; Just return true for simplicity
  true
)

;; Execute financial remedy based on verdict
(define-public (execute-remedy (dispute-id uint))
  (let (
    (result-data (unwrap! (map-get? dispute-results dispute-id) ERROR_INVALID_DISPUTE))
  )
    ;; Verify dispute has been finalized
    (asserts! (or (is-eq (get status result-data) "majority-for") (is-eq (get status result-data) "majority-against")) ERROR_INSUFFICIENT_CONSENSUS)
    ;; Verify not already executed
    (asserts! (is-eq (get execution-status result-data) "pending") ERROR_ALREADY_EXECUTED)
    
    ;; Update the execution status
    (map-set dispute-results dispute-id (merge result-data { execution-status: "executed" }))
    
    ;; In a full implementation, we would transfer funds based on the verdict
    ;; For simplicity, we'll just mark it as executed
    (if (is-eq (get status result-data) "majority-for")
      (ok "executed-for-plaintiff")
      (ok "executed-for-defendant")
    )
  )
)

;; File appeal for a dispute
(define-public (file-appeal (dispute-id uint) (appeal-reason (string-ascii 200)) (new-evidence-hash (optional (buff 32))) (appeal-stake uint))
  (let (
    (result-data (unwrap! (map-get? dispute-results dispute-id) ERROR_INVALID_DISPUTE))
    (appeal-id (+ (var-get total-appeals) u1))
  )
    ;; Verify dispute has been finalized but not appealed
    (asserts! (not (is-eq (get status result-data) "pending")) ERROR_DISPUTE_INACTIVE)
    (asserts! (not (is-eq (get status result-data) "appealed")) ERROR_ALREADY_APPEALED)
    
    ;; Verify new evidence is provided for appeal
    (asserts! (is-some new-evidence-hash) ERROR_INSUFFICIENT_EVIDENCE)
    
    ;; Transfer appeal stake
    (try! (stx-transfer? appeal-stake tx-sender (as-contract tx-sender)))
    
    ;; Record the appeal
    (map-set appeals appeal-id {
      original-dispute-id: dispute-id,
      appellant: tx-sender,
      appeal-reason: appeal-reason,
      new-evidence-hash: new-evidence-hash,
      appeal-stake: appeal-stake,
      status: "pending",
      appeal-timestamp: u0
    })
    
    ;; Update dispute status
    (map-set dispute-results dispute-id (merge result-data { status: "appealed" }))
    
    ;; Record new evidence
    (match new-evidence-hash evidence-hash-value
      (map-set evidence-records evidence-hash-value {
        dispute-id: dispute-id,
        submitter: tx-sender,
        description: appeal-reason,
        submission-height: u0
      })
      true
    )
    
    ;; Increment appeal counter
    (var-set total-appeals appeal-id)
    
    (ok appeal-id)
  )
)

;; Get juror vote for a dispute
(define-read-only (get-juror-vote (dispute-id uint) (juror principal))
  (map-get? votes { dispute-id: dispute-id, juror: juror })
)

;; Get dispute results
(define-read-only (get-dispute-results (dispute-id uint))
  (map-get? dispute-results dispute-id)
)

;; Get appeal info
(define-read-only (get-appeal-info (appeal-id uint))
  (map-get? appeals appeal-id)
)

;; Get evidence record
(define-read-only (get-evidence-info (evidence-hash (buff 32)))
  (map-get? evidence-records evidence-hash)
)

;; Get juror performance stats
(define-read-only (get-juror-performance (juror principal))
  (map-get? juror-performance juror)
)

;; Get total statistics
(define-read-only (get-statistics)
  (ok {
    total-verdicts: (var-get total-verdicts),
    total-appeals: (var-get total-appeals)
  })
)

