;; Decentralized Scholarship Fund
;; A community-governed scholarship funding system with transparent allocation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-insufficient-funds (err u102))
(define-constant err-already-voted (err u103))
(define-constant err-voting-closed (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-already-disbursed (err u106))
(define-constant err-not-approved (err u107))
(define-constant err-invalid-status (err u108))
(define-constant err-unauthorized (err u109))
(define-constant err-voting-active (err u110))
(define-constant err-paused (err u111))

;; Application status constants
(define-constant status-pending u1)
(define-constant status-voting u2)
(define-constant status-approved u3)
(define-constant status-rejected u4)
(define-constant status-disbursed u5)
(define-constant status-cancelled u6)

;; Data Variables
(define-data-var total-fund-balance uint u0)
(define-data-var application-counter uint u0)
(define-data-var minimum-application-amount uint u1000000)
(define-data-var voting-duration uint u144)
(define-data-var approval-threshold uint u60)
(define-data-var contract-paused bool false)
(define-data-var total-disbursed uint u0)
(define-data-var total-contributors uint u0)

;; Data Maps
(define-map contributors 
  principal 
  {
    amount: uint,
    contributed-at: uint,
    total-votes-cast: uint
  }
)

(define-map applications
  uint
  {
    applicant: principal,
    amount-requested: uint,
    purpose: (string-ascii 500),
    submitted-at: uint,
    status: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    voting-ends-at: uint,
    disbursed-at: uint
  }
)

(define-map application-votes
  {application-id: uint, voter: principal}
  {
    vote-for: bool,
    weight: uint,
    voted-at: uint
  }
)

(define-map disbursement-history
  uint
  {
    recipient: principal,
    amount: uint,
    disbursed-at: uint,
    application-id: uint
  }
)

(define-map contributor-stats
  principal
  {
    applications-supported: uint,
    applications-opposed: uint,
    total-vote-weight: uint
  }
)

;; Private Functions
(define-private (calculate-vote-weight (contributor-amount uint) (total-balance uint))
  (if (is-eq total-balance u0)
    u0
    (/ (* contributor-amount u100) total-balance)
  )
)

(define-private (is-voting-period-active (voting-ends-at uint))
  (< stacks-block-height voting-ends-at)
)

(define-private (has-quorum (total-voters uint) (total-contributors-count uint))
  (if (is-eq total-contributors-count u0)
    false
    (>= (/ (* total-voters u100) total-contributors-count) u10)
  )
)

(define-private (is-approved (votes-for uint) (votes-against uint))
  (let
    (
      (total-votes (+ votes-for votes-against))
    )
    (if (is-eq total-votes u0)
      false
      (>= (/ (* votes-for u100) total-votes) (var-get approval-threshold))
    )
  )
)

(define-private (update-contributor-stats (voter principal) (vote-for bool) (weight uint))
  (let
    (
      (current-stats (default-to 
        {applications-supported: u0, applications-opposed: u0, total-vote-weight: u0}
        (map-get? contributor-stats voter)
      ))
    )
    (map-set contributor-stats voter
      {
        applications-supported: (if vote-for 
          (+ (get applications-supported current-stats) u1)
          (get applications-supported current-stats)
        ),
        applications-opposed: (if vote-for
          (get applications-opposed current-stats)
          (+ (get applications-opposed current-stats) u1)
        ),
        total-vote-weight: (+ (get total-vote-weight current-stats) weight)
      }
    )
  )
)

;; Read-only Functions
(define-read-only (get-fund-balance)
  (ok (var-get total-fund-balance))
)

(define-read-only (get-contributor-info (contributor principal))
  (ok (map-get? contributors contributor))
)

(define-read-only (get-application (application-id uint))
  (ok (map-get? applications application-id))
)

(define-read-only (get-vote-info (application-id uint) (voter principal))
  (ok (map-get? application-votes {application-id: application-id, voter: voter}))
)

(define-read-only (get-contributor-statistics (contributor principal))
  (ok (map-get? contributor-stats contributor))
)

(define-read-only (get-contract-parameters)
  (ok {
    minimum-application-amount: (var-get minimum-application-amount),
    voting-duration: (var-get voting-duration),
    approval-threshold: (var-get approval-threshold),
    contract-paused: (var-get contract-paused),
    total-contributors: (var-get total-contributors),
    total-disbursed: (var-get total-disbursed)
  })
)

(define-read-only (get-application-status (application-id uint))
  (match (map-get? applications application-id)
    app (ok (get status app))
    (err err-not-found)
  )
)

(define-read-only (get-total-applications)
  (ok (var-get application-counter))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

;; Public Functions

;; Contribute to the scholarship fund
(define-public (contribute (amount uint))
  (let
    (
      (contributor-data (default-to 
        {amount: u0, contributed-at: stacks-block-height, total-votes-cast: u0}
        (map-get? contributors tx-sender)
      ))
      (is-new-contributor (is-eq (get amount contributor-data) u0))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set contributors tx-sender
      {
        amount: (+ (get amount contributor-data) amount),
        contributed-at: stacks-block-height,
        total-votes-cast: (get total-votes-cast contributor-data)
      }
    )
    
    (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
    
    (if is-new-contributor
      (var-set total-contributors (+ (var-get total-contributors) u1))
      true
    )
    
    (ok true)
  )
)

;; Submit a scholarship application
(define-public (submit-application (amount-requested uint) (purpose (string-ascii 500)))
  (let
    (
      (new-application-id (+ (var-get application-counter) u1))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (>= amount-requested (var-get minimum-application-amount)) err-invalid-amount)
    (asserts! (<= amount-requested (var-get total-fund-balance)) err-insufficient-funds)
    
    (map-set applications new-application-id
      {
        applicant: tx-sender,
        amount-requested: amount-requested,
        purpose: purpose,
        submitted-at: stacks-block-height,
        status: status-pending,
        votes-for: u0,
        votes-against: u0,
        total-voters: u0,
        voting-ends-at: u0,
        disbursed-at: u0
      }
    )
    
    (var-set application-counter new-application-id)
    (ok new-application-id)
  )
)

;; Start voting period for an application
(define-public (start-voting (application-id uint))
  (let
    (
      (app (unwrap! (map-get? applications application-id) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq (get status app) status-pending) err-invalid-status)
    
    (map-set applications application-id
      (merge app {
        status: status-voting,
        voting-ends-at: (+ stacks-block-height (var-get voting-duration))
      })
    )
    
    (ok true)
  )
)

;; Cast vote on an application
(define-public (vote-on-application (application-id uint) (vote-for bool))
  (let
    (
      (app (unwrap! (map-get? applications application-id) err-not-found))
      (contributor-data (unwrap! (map-get? contributors tx-sender) err-unauthorized))
      (vote-weight (calculate-vote-weight 
        (get amount contributor-data) 
        (var-get total-fund-balance)
      ))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq (get status app) status-voting) err-invalid-status)
    (asserts! (is-voting-period-active (get voting-ends-at app)) err-voting-closed)
    (asserts! (is-none (map-get? application-votes {application-id: application-id, voter: tx-sender})) 
      err-already-voted)
    
    (map-set application-votes 
      {application-id: application-id, voter: tx-sender}
      {
        vote-for: vote-for,
        weight: vote-weight,
        voted-at: stacks-block-height
      }
    )
    
    (map-set applications application-id
      (merge app {
        votes-for: (if vote-for (+ (get votes-for app) vote-weight) (get votes-for app)),
        votes-against: (if vote-for (get votes-against app) (+ (get votes-against app) vote-weight)),
        total-voters: (+ (get total-voters app) u1)
      })
    )
    
    (map-set contributors tx-sender
      (merge contributor-data {
        total-votes-cast: (+ (get total-votes-cast contributor-data) u1)
      })
    )
    
    (update-contributor-stats tx-sender vote-for vote-weight)
    
    (ok true)
  )
)

;; Finalize voting and determine application outcome
(define-public (finalize-voting (application-id uint))
  (let
    (
      (app (unwrap! (map-get? applications application-id) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq (get status app) status-voting) err-invalid-status)
    (asserts! (not (is-voting-period-active (get voting-ends-at app))) err-voting-active)
    (asserts! (has-quorum (get total-voters app) (var-get total-contributors)) err-invalid-status)
    
    (let
      (
        (approved (is-approved (get votes-for app) (get votes-against app)))
      )
      (map-set applications application-id
        (merge app {
          status: (if approved status-approved status-rejected)
        })
      )
      
      (ok approved)
    )
  )
)

;; Disburse funds for an approved application
(define-public (disburse-scholarship (application-id uint))
  (let
    (
      (app (unwrap! (map-get? applications application-id) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq (get status app) status-approved) err-not-approved)
    (asserts! (<= (get amount-requested app) (var-get total-fund-balance)) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? (get amount-requested app) tx-sender (get applicant app))))
    
    (map-set applications application-id
      (merge app {
        status: status-disbursed,
        disbursed-at: stacks-block-height
      })
    )
    
    (map-set disbursement-history application-id
      {
        recipient: (get applicant app),
        amount: (get amount-requested app),
        disbursed-at: stacks-block-height,
        application-id: application-id
      }
    )
    
    (var-set total-fund-balance (- (var-get total-fund-balance) (get amount-requested app)))
    (var-set total-disbursed (+ (var-get total-disbursed) (get amount-requested app)))
    
    (ok true)
  )
)

;; Cancel an application (only by applicant before voting starts)
(define-public (cancel-application (application-id uint))
  (let
    (
      (app (unwrap! (map-get? applications application-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get applicant app)) err-unauthorized)
    (asserts! (is-eq (get status app) status-pending) err-invalid-status)
    
    (map-set applications application-id
      (merge app {status: status-cancelled})
    )
    
    (ok true)
  )
)

;; Admin Functions

;; Update minimum application amount
(define-public (set-minimum-amount (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-amount u0) err-invalid-amount)
    (var-set minimum-application-amount new-amount)
    (ok true)
  )
)

;; Update voting duration
(define-public (set-voting-duration (new-duration uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-duration u0) err-invalid-amount)
    (var-set voting-duration new-duration)
    (ok true)
  )
)

;; Update approval threshold
(define-public (set-approval-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (>= new-threshold u1) (<= new-threshold u100)) err-invalid-amount)
    (var-set approval-threshold new-threshold)
    (ok true)
  )
)

;; Pause or unpause contract
(define-public (set-contract-paused (paused bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused paused)
    (ok true)
  )
)

