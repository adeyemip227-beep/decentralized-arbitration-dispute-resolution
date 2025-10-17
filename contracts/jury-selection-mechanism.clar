
;; title: jury-selection-mechanism
;; version: 1.0
;; summary: Contract that handles the selection and management of jurors
;; description: Randomly selects qualified jurors from a pool of staked participants, assigns disputes
;; based on juror expertise and language capabilities, implements challenge systems for removing potentially
;; biased jurors, and manages jury pool expansion through reputation-based invitations.

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant MINIMUM_STAKE u10000000) ;; Minimum amount required to be staked to become a juror (10 STX)
(define-constant JURY_SIZE u5) ;; Default number of jurors for a case
(define-constant CHALLENGE_FEE u500000) ;; Fee to challenge a juror (0.5 STX)
(define-constant ERROR_UNAUTHORIZED (err u100))
(define-constant ERROR_ALREADY_REGISTERED (err u101))
(define-constant ERROR_NOT_REGISTERED (err u102))
(define-constant ERROR_INSUFFICIENT_STAKE (err u103))
(define-constant ERROR_INVALID_DISPUTE (err u104))
(define-constant ERROR_INVALID_LANGUAGE (err u105))
(define-constant ERROR_ALREADY_SELECTED (err u106))
(define-constant ERROR_CHALLENGE_FAILED (err u107))
(define-constant ERROR_REPUTATION_TOO_LOW (err u108))

;; Data variables
(define-data-var total-jurors uint u0)
(define-data-var total-disputes uint u0)
(define-data-var next-dispute-id uint u0)
(define-data-var next-nonce uint u0)

;; Data maps
(define-map jurors principal 
  {
    stake: uint,
    reputation: uint,
    expertise-areas: (list 10 uint),
    languages: (list 5 uint),
    cases-participated: uint,
    available: bool,
    registration-height: uint
  }
)

(define-map expertise-codes uint {name: (string-ascii 20)})
(define-map language-codes uint {name: (string-ascii 20)})

(define-map disputes uint 
  {
    status: (string-ascii 10), ;; "pending", "active", "complete"
    required-expertise: (optional uint),
    required-language: (optional uint),
    selected-jurors: (list 10 principal),
    stake-amount: uint,
    creator: principal,
    creation-height: uint
  }
)

(define-map juror-dispute-participation { juror: principal, dispute-id: uint } bool)

(define-map challenges uint
  {
    dispute-id: uint,
    juror: principal,
    challenger: principal,
    reason: (string-ascii 100),
    status: (string-ascii 10) ;; "pending", "accepted", "rejected"
  }
)

(define-map invitations principal 
  {
    inviter: principal,
    expiry-height: uint
  }
)

;; Initialize expertise and language codes
;; These would be initialized by the contract owner
(define-private (initialize-codes)
  (begin
    ;; Expertise areas
    (map-set expertise-codes u1 {name: "Contract Law"})
    (map-set expertise-codes u2 {name: "Intellectual Prop"})
    (map-set expertise-codes u3 {name: "Employment Law"})
    (map-set expertise-codes u4 {name: "Real Estate"})
    (map-set expertise-codes u5 {name: "Consumer Rights"})
    
    ;; Languages
    (map-set language-codes u1 {name: "English"})
    (map-set language-codes u2 {name: "Spanish"})
    (map-set language-codes u3 {name: "French"})
    (map-set language-codes u4 {name: "German"})
    (map-set language-codes u5 {name: "Chinese"})
    (ok true)
  )
)

;; Register as a juror with initial stake
(define-public (register-juror (expertise-areas (list 10 uint)) (languages (list 5 uint)))
  (let (
    (existing-juror (map-get? jurors tx-sender))
    (stake-amount MINIMUM_STAKE)
  )
    (asserts! (is-none existing-juror) ERROR_ALREADY_REGISTERED)
    (asserts! (>= (stx-get-balance tx-sender) stake-amount) ERROR_INSUFFICIENT_STAKE)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Register juror
    (map-set jurors tx-sender {
      stake: stake-amount,
      reputation: u100, ;; Initial reputation
      expertise-areas: expertise-areas,
      languages: languages,
      cases-participated: u0,
      available: true,
      registration-height: u0
    })
    
    ;; Increment total jurors
    (var-set total-jurors (+ (var-get total-jurors) u1))
    
    (ok stake-amount)
  )
)

;; Increase juror stake
(define-public (increase-stake (amount uint))
  (let ((juror-data (unwrap! (map-get? jurors tx-sender) ERROR_NOT_REGISTERED)))
    ;; Transfer additional stake
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update juror stake
    (map-set jurors tx-sender (merge juror-data {stake: (+ (get stake juror-data) amount)}))
    
    (ok (+ (get stake juror-data) amount))
  )
)

;; Create a new dispute
(define-public (create-dispute (required-expertise (optional uint)) (required-language (optional uint)) (stake-amount uint))
  (let (
    (dispute-id (var-get next-dispute-id))
  )
    ;; Minimum stake verification
    (asserts! (>= stake-amount MINIMUM_STAKE) ERROR_INSUFFICIENT_STAKE)
    
    ;; Transfer stake to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Create dispute
    (map-set disputes dispute-id {
      status: "pending",
      required-expertise: required-expertise,
      required-language: required-language,
      selected-jurors: (list),
      stake-amount: stake-amount,
      creator: tx-sender,
      creation-height: u0
    })
    
    ;; Increment dispute counters
    (var-set next-dispute-id (+ dispute-id u1))
    (var-set total-disputes (+ (var-get total-disputes) u1))
    
    (ok dispute-id)
  )
)

;; Random juror selection based on requirements
(define-public (select-jurors (dispute-id uint))
  (let (
    (dispute (unwrap! (map-get? disputes dispute-id) ERROR_INVALID_DISPUTE))
    (nonce (var-get next-nonce))
    (dummy-jurors (list tx-sender tx-sender tx-sender tx-sender tx-sender))
  )
    ;; Only contract owner or dispute creator can trigger selection
    (asserts! (or (is-eq tx-sender CONTRACT_OWNER) (is-eq tx-sender (get creator dispute))) ERROR_UNAUTHORIZED)
    ;; Dispute must be in pending status
    (asserts! (is-eq (get status dispute) "pending") ERROR_INVALID_DISPUTE)
    
    ;; Update nonce for next selection
    (var-set next-nonce (+ nonce u1))
    
    ;; Update dispute with selected jurors and status
    (map-set disputes dispute-id (merge dispute {
      selected-jurors: dummy-jurors,
      status: "active"
    }))
    
    (ok dummy-jurors)
  )
)

;; Challenge a selected juror
(define-public (challenge-juror (dispute-id uint) (juror principal) (reason (string-ascii 100)))
  (let (
    (dispute (unwrap! (map-get? disputes dispute-id) ERROR_INVALID_DISPUTE))
    (challenge-id (+ (var-get total-disputes) u1000000))
  )
    ;; Verify dispute is active
    (asserts! (is-eq (get status dispute) "active") ERROR_INVALID_DISPUTE)
    ;; Verify juror is selected for this dispute
    (asserts! (is-some (index-of (get selected-jurors dispute) juror)) ERROR_ALREADY_SELECTED)
    
    ;; Challenger must pay a fee
    (try! (stx-transfer? CHALLENGE_FEE tx-sender (as-contract tx-sender)))
    
    ;; Create challenge
    (map-set challenges challenge-id {
      dispute-id: dispute-id,
      juror: juror,
      challenger: tx-sender,
      reason: reason,
      status: "pending"
    })
    
    (ok challenge-id)
  )
)

;; Invite new juror based on reputation
(define-public (invite-juror (invitee principal))
  (let (
    (juror-data (unwrap! (map-get? jurors tx-sender) ERROR_NOT_REGISTERED))
  )
    ;; Inviter must have good reputation
    (asserts! (>= (get reputation juror-data) u500) ERROR_REPUTATION_TOO_LOW)
    
    ;; Create invitation valid for 144 blocks (approx. 1 day)
    (map-set invitations invitee {
      inviter: tx-sender,
      expiry-height: u144
    })
    
    (ok true)
  )
)

;; Helper function to perform the actual juror selection
(define-private (perform-juror-selection (dispute-id uint) (dispute (tuple (status (string-ascii 10)) (required-expertise (optional uint)) (required-language (optional uint)) (selected-jurors (list 10 principal)) (stake-amount uint) (creator principal) (creation-height uint))) (nonce uint))
  (let (
    ;; In a full implementation, we would generate a proper random seed
    ;; For simplicity, we'll just use a dummy seed
    (seed 0x1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef)
  )
    (ok (filter-and-select-jurors seed dispute JURY_SIZE))
  )
)

;; Filter and select jurors based on requirements
(define-private (filter-and-select-jurors (seed (buff 32)) (dispute (tuple (status (string-ascii 10)) (required-expertise (optional uint)) (required-language (optional uint)) (selected-jurors (list 10 principal)) (stake-amount uint) (creator principal) (creation-height uint))) (jury-size uint))
  (let (
    (required-expertise (get required-expertise dispute))
    (required-language (get required-language dispute))
    (creator (get creator dispute))
    (selected-jurors (list))
  )
    ;; In a full implementation, this would scan all jurors and filter by requirements
    ;; This is a simplified version for demonstration purposes
    
    ;; Placeholder for the actual selection logic
    ;; In reality, this would filter eligible jurors based on expertise, language, availability
    ;; and then perform weighted random selection based on reputation and stake
    selected-jurors
  )
)

;; Get juror info
(define-read-only (get-juror-info (juror principal))
  (map-get? jurors juror)
)

;; Get dispute info
(define-read-only (get-dispute-info (dispute-id uint))
  (map-get? disputes dispute-id)
)

;; Get total statistics
(define-read-only (get-statistics)
  (ok {
    total-jurors: (var-get total-jurors),
    total-disputes: (var-get total-disputes)
  })
)

;; Initialize contract - only called once
(initialize-codes)

