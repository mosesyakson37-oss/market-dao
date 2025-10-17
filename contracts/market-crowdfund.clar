;; title: market-crowdfund
;; version: 1.0.0
;; summary: Main contract managing crowdfunding campaigns, voting, and fund distribution for MarketDAO
;; description: Handles market campaign creation, community funding, democratic voting, and vendor payment distribution

;; ===== CONSTANTS =====
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MINIMUM-CONTRIBUTION u100000) ;; 0.1 STX minimum contribution
(define-constant VOTING-PERIOD u1008) ;; ~1 week in blocks
(define-constant CAMPAIGN-DURATION u2016) ;; ~2 weeks in blocks
(define-constant MINIMUM-CAMPAIGN-GOAL u10000000) ;; 10 STX minimum campaign goal

;; Error constants
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-UNAUTHORIZED (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-CAMPAIGN-INACTIVE (err u104))
(define-constant ERR-CAMPAIGN-ENDED (err u105))
(define-constant ERR-CAMPAIGN-ACTIVE (err u106))
(define-constant ERR-ALREADY-VOTED (err u107))
(define-constant ERR-INSUFFICIENT-FUNDS (err u108))
(define-constant ERR-GOAL-NOT-REACHED (err u109))
(define-constant ERR-ALREADY-DISTRIBUTED (err u110))
(define-constant ERR-NO-CONTRIBUTIONS (err u111))

;; ===== DATA VARIABLES =====
(define-data-var campaign-counter uint u0)
(define-data-var total-funds-raised uint u0)
(define-data-var active-campaigns uint u0)
(define-data-var dao-active bool true)

;; ===== DATA MAPS =====
;; Market campaigns
(define-map campaigns
  uint ;; campaign-id
  {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    location: (string-ascii 100),
    funding-goal: uint,
    current-funding: uint,
    start-block: uint,
    end-block: uint,
    is-active: bool,
    goal-reached: bool,
    funds-distributed: bool,
    total-contributors: uint
  }
)

;; Community contributions to campaigns
(define-map contributions
  { campaign-id: uint, contributor: principal }
  {
    amount: uint,
    contribution-date: uint,
    voting-power: uint
  }
)

;; Vendor funding proposals within campaigns
(define-map vendor-proposals
  uint ;; proposal-id
  {
    campaign-id: uint,
    vendor: principal,
    requested-amount: uint,
    description: (string-ascii 500),
    votes-for: uint,
    votes-against: uint,
    voting-end-block: uint,
    is-approved: bool,
    is-funded: bool
  }
)

;; Voting records for vendor proposals
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool, ;; true = for, false = against
    voting-power: uint,
    timestamp: uint
  }
)

;; Campaign statistics and metrics
(define-map campaign-stats
  uint ;; campaign-id
  {
    vendor-applications: uint,
    approved-vendors: uint,
    total-distributed: uint,
    market-date: uint,
    success-rating: uint ;; 1-10 scale
  }
)

;; Track proposal counter
(define-data-var proposal-counter uint u0)

;; ===== CAMPAIGN MANAGEMENT FUNCTIONS =====
;; Create a new market campaign
(define-public (create-campaign
  (title (string-ascii 100))
  (description (string-ascii 500))
  (location (string-ascii 100))
  (funding-goal uint)
  )
  (let (
    (campaign-id (+ (var-get campaign-counter) u1))
    (creator tx-sender)
    (end-block (+ stacks-block-height CAMPAIGN-DURATION))
  )
    (asserts! (var-get dao-active) ERR-UNAUTHORIZED)
    (asserts! (>= funding-goal MINIMUM-CAMPAIGN-GOAL) ERR-INVALID-AMOUNT)
    (asserts! (> (len title) u0) ERR-INVALID-AMOUNT)
    (asserts! (> (len description) u0) ERR-INVALID-AMOUNT)
    
    (map-set campaigns campaign-id {
      creator: creator,
      title: title,
      description: description,
      location: location,
      funding-goal: funding-goal,
      current-funding: u0,
      start-block: stacks-block-height,
      end-block: end-block,
      is-active: true,
      goal-reached: false,
      funds-distributed: false,
      total-contributors: u0
    })
    
    ;; Initialize campaign stats
    (map-set campaign-stats campaign-id {
      vendor-applications: u0,
      approved-vendors: u0,
      total-distributed: u0,
      market-date: u0,
      success-rating: u0
    })
    
    (var-set campaign-counter campaign-id)
    (var-set active-campaigns (+ (var-get active-campaigns) u1))
    (ok campaign-id)
  )
)

;; Contribute STX to a campaign
(define-public (contribute-to-campaign (campaign-id uint) (amount uint))
  (let (
    (campaign (unwrap! (map-get? campaigns campaign-id) ERR-NOT-FOUND))
    (contributor tx-sender)
  )
    (asserts! (get is-active campaign) ERR-CAMPAIGN-INACTIVE)
    (asserts! (<= stacks-block-height (get end-block campaign)) ERR-CAMPAIGN-ENDED)
    (asserts! (>= amount MINIMUM-CONTRIBUTION) ERR-INVALID-AMOUNT)
    
    ;; Transfer STX from contributor to contract
    (try! (stx-transfer? amount contributor (as-contract tx-sender)))
    
    ;; Calculate voting power (proportional to contribution)
    (let (
      (voting-power (/ amount u1000000)) ;; 1 voting power per 1 STX
      (existing-contribution (map-get? contributions { campaign-id: campaign-id, contributor: contributor }))
      (new-funding (+ (get current-funding campaign) amount))
    )
      (match existing-contribution
        existing
        ;; Update existing contribution
        (map-set contributions { campaign-id: campaign-id, contributor: contributor }
          {
            amount: (+ (get amount existing) amount),
            contribution-date: stacks-block-height,
            voting-power: (+ (get voting-power existing) voting-power)
          }
        )
        ;; New contribution
        (begin
          (map-set contributions { campaign-id: campaign-id, contributor: contributor }
            {
              amount: amount,
              contribution-date: stacks-block-height,
              voting-power: voting-power
            }
          )
          ;; Increment contributor count for new contributors
          (map-set campaigns campaign-id
            (merge campaign { total-contributors: (+ (get total-contributors campaign) u1) })
          )
        )
      )
      
      ;; Update campaign funding
      (map-set campaigns campaign-id
        (merge campaign {
          current-funding: new-funding,
          goal-reached: (>= new-funding (get funding-goal campaign))
        })
      )
      
      ;; Update global stats
      (var-set total-funds-raised (+ (var-get total-funds-raised) amount))
      (ok { campaign-id: campaign-id, amount: amount, voting-power: voting-power })
    )
  )
)

;; ===== VENDOR PROPOSAL FUNCTIONS =====
;; Create a vendor funding proposal within a campaign
(define-public (create-vendor-proposal
  (campaign-id uint)
  (requested-amount uint)
  (description (string-ascii 500))
  )
  (let (
    (campaign (unwrap! (map-get? campaigns campaign-id) ERR-NOT-FOUND))
    (vendor tx-sender)
    (proposal-id (+ (var-get proposal-counter) u1))
    (voting-end-block (+ stacks-block-height VOTING-PERIOD))
  )
    (asserts! (get is-active campaign) ERR-CAMPAIGN-INACTIVE)
    (asserts! (> requested-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> (len description) u0) ERR-INVALID-AMOUNT)
    
    (map-set vendor-proposals proposal-id {
      campaign-id: campaign-id,
      vendor: vendor,
      requested-amount: requested-amount,
      description: description,
      votes-for: u0,
      votes-against: u0,
      voting-end-block: voting-end-block,
      is-approved: false,
      is-funded: false
    })
    
    ;; Update campaign stats
    (let (
      (stats (unwrap-panic (map-get? campaign-stats campaign-id)))
    )
      (map-set campaign-stats campaign-id
        (merge stats {
          vendor-applications: (+ (get vendor-applications stats) u1)
        })
      )
    )
    
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

;; Vote on a vendor proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let (
    (proposal (unwrap! (map-get? vendor-proposals proposal-id) ERR-NOT-FOUND))
    (voter tx-sender)
    (campaign-id (get campaign-id proposal))
    (contribution (unwrap! (map-get? contributions { campaign-id: campaign-id, contributor: voter }) ERR-UNAUTHORIZED))
    (voting-power (get voting-power contribution))
  )
    (asserts! (<= stacks-block-height (get voting-end-block proposal)) ERR-CAMPAIGN-ENDED)
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })) ERR-ALREADY-VOTED)
    (asserts! (> voting-power u0) ERR-NO-CONTRIBUTIONS)
    
    ;; Record vote
    (map-set proposal-votes { proposal-id: proposal-id, voter: voter } {
      vote: vote,
      voting-power: voting-power,
      timestamp: stacks-block-height
    })
    
    ;; Update proposal vote counts
    (map-set vendor-proposals proposal-id
      (if vote
        (merge proposal { votes-for: (+ (get votes-for proposal) voting-power) })
        (merge proposal { votes-against: (+ (get votes-against proposal) voting-power) })
      )
    )
    
    (ok { proposal-id: proposal-id, vote: vote, voting-power: voting-power })
  )
)

;; Finalize proposal voting and determine approval
(define-public (finalize-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? vendor-proposals proposal-id) ERR-NOT-FOUND))
  )
    (asserts! (>= stacks-block-height (get voting-end-block proposal)) ERR-CAMPAIGN-ACTIVE)
    (asserts! (not (get is-approved proposal)) ERR-ALREADY-DISTRIBUTED) ;; Not already finalized
    
    (let (
      (is-approved (> (get votes-for proposal) (get votes-against proposal)))
    )
      (map-set vendor-proposals proposal-id
        (merge proposal { is-approved: is-approved })
      )
      
      ;; Update campaign stats if approved
      (if is-approved
        (let (
          (campaign-id (get campaign-id proposal))
          (stats (unwrap-panic (map-get? campaign-stats campaign-id)))
        )
          (map-set campaign-stats campaign-id
            (merge stats {
              approved-vendors: (+ (get approved-vendors stats) u1)
            })
          )
        )
        true
      )
      
      (ok is-approved)
    )
  )
)

;; ===== FUND DISTRIBUTION FUNCTIONS =====
;; Distribute funds to approved vendors
(define-public (distribute-funds (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? vendor-proposals proposal-id) ERR-NOT-FOUND))
    (campaign (unwrap! (map-get? campaigns (get campaign-id proposal)) ERR-NOT-FOUND))
  )
    (asserts! (get is-approved proposal) ERR-UNAUTHORIZED)
    (asserts! (not (get is-funded proposal)) ERR-ALREADY-DISTRIBUTED)
    (asserts! (get goal-reached campaign) ERR-GOAL-NOT-REACHED)
    (asserts! (>= (get current-funding campaign) (get requested-amount proposal)) ERR-INSUFFICIENT-FUNDS)
    
    ;; Transfer funds to vendor
    (try! (as-contract (stx-transfer? (get requested-amount proposal) tx-sender (get vendor proposal))))
    
    ;; Mark proposal as funded
    (map-set vendor-proposals proposal-id
      (merge proposal { is-funded: true })
    )
    
    ;; Update campaign funding
    (let (
      (new-funding (- (get current-funding campaign) (get requested-amount proposal)))
    )
      (map-set campaigns (get campaign-id proposal)
        (merge campaign { current-funding: new-funding })
      )
    )
    
    ;; Update campaign stats
    (let (
      (stats (unwrap-panic (map-get? campaign-stats (get campaign-id proposal))))
    )
      (map-set campaign-stats (get campaign-id proposal)
        (merge stats {
          total-distributed: (+ (get total-distributed stats) (get requested-amount proposal))
        })
      )
    )
    
    (ok (get requested-amount proposal))
  )
)

;; Close campaign and handle remaining funds
(define-public (close-campaign (campaign-id uint))
  (let (
    (campaign (unwrap! (map-get? campaigns campaign-id) ERR-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender (get creator campaign)) (is-eq tx-sender CONTRACT-OWNER)) ERR-UNAUTHORIZED)
    (asserts! (>= stacks-block-height (get end-block campaign)) ERR-CAMPAIGN-ACTIVE)
    (asserts! (get is-active campaign) ERR-CAMPAIGN-INACTIVE)
    
    ;; Mark campaign as inactive
    (map-set campaigns campaign-id
      (merge campaign { is-active: false })
    )
    
    (var-set active-campaigns (- (var-get active-campaigns) u1))
    (ok true)
  )
)

;; ===== REFUND FUNCTIONS =====
;; Allow contributors to claim refunds if campaign goal not reached
(define-public (claim-refund (campaign-id uint))
  (let (
    (campaign (unwrap! (map-get? campaigns campaign-id) ERR-NOT-FOUND))
    (contributor tx-sender)
    (contribution (unwrap! (map-get? contributions { campaign-id: campaign-id, contributor: contributor }) ERR-NOT-FOUND))
  )
    (asserts! (not (get is-active campaign)) ERR-CAMPAIGN-ACTIVE)
    (asserts! (not (get goal-reached campaign)) ERR-GOAL-NOT-REACHED)
    (asserts! (> (get amount contribution) u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer refund to contributor
    (try! (as-contract (stx-transfer? (get amount contribution) tx-sender contributor)))
    
    ;; Clear contribution record
    (map-delete contributions { campaign-id: campaign-id, contributor: contributor })
    
    (ok (get amount contribution))
  )
)

;; ===== ADMIN FUNCTIONS =====
;; Toggle DAO active status
(define-public (toggle-dao-status)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set dao-active (not (var-get dao-active)))
    (ok (var-get dao-active))
  )
)

;; Update campaign success rating (post-market evaluation)
(define-public (rate-campaign (campaign-id uint) (rating uint))
  (let (
    (stats (unwrap! (map-get? campaign-stats campaign-id) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (and (>= rating u1) (<= rating u10)) ERR-INVALID-AMOUNT)
    
    (map-set campaign-stats campaign-id
      (merge stats { success-rating: rating })
    )
    (ok rating)
  )
)

;; ===== READ-ONLY FUNCTIONS =====
;; Get campaign details
(define-read-only (get-campaign (campaign-id uint))
  (map-get? campaigns campaign-id)
)

;; Get contribution details
(define-read-only (get-contribution (campaign-id uint) (contributor principal))
  (map-get? contributions { campaign-id: campaign-id, contributor: contributor })
)

;; Get vendor proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? vendor-proposals proposal-id)
)

;; Get vote details
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

;; Get campaign statistics
(define-read-only (get-campaign-stats (campaign-id uint))
  (map-get? campaign-stats campaign-id)
)

;; Get total campaigns created
(define-read-only (get-campaign-counter)
  (var-get campaign-counter)
)

;; Get total proposals created
(define-read-only (get-proposal-counter)
  (var-get proposal-counter)
)

;; Get total funds raised across all campaigns
(define-read-only (get-total-funds-raised)
  (var-get total-funds-raised)
)

;; Get number of active campaigns
(define-read-only (get-active-campaigns)
  (var-get active-campaigns)
)

;; Check if DAO is active
(define-read-only (is-dao-active)
  (var-get dao-active)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

;; Calculate campaign progress percentage
(define-read-only (get-campaign-progress (campaign-id uint))
  (match (map-get? campaigns campaign-id)
    campaign
    (let (
      (current (get current-funding campaign))
      (goal (get funding-goal campaign))
    )
      (if (> goal u0)
        (ok (/ (* current u100) goal))
        (ok u0)
      )
    )
    ERR-NOT-FOUND
  )
)

