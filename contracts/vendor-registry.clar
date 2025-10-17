;; title: vendor-registry
;; version: 1.0.0
;; summary: Contract for managing vendor registrations and marketplace participation in MarketDAO
;; description: Handles vendor registration, profiles, applications, and reputation tracking for local food markets

;; ===== CONSTANTS =====
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-UNAUTHORIZED (err u103))
(define-constant ERR-INVALID-INPUT (err u104))
(define-constant ERR-INACTIVE-VENDOR (err u105))
(define-constant ERR-APPLICATION-EXISTS (err u106))
(define-constant ERR-INVALID-RATING (err u107))

;; ===== DATA VARIABLES =====
(define-data-var total-vendors uint u0)
(define-data-var registry-active bool true)
(define-data-var application-counter uint u0)
(define-data-var minimum-rating uint u1) ;; Minimum rating 1-10
(define-data-var maximum-rating uint u10) ;; Maximum rating 1-10

;; ===== DATA MAPS =====
;; Vendor profiles
(define-map vendors
  principal
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50), ;; e.g., "produce", "dairy", "bakery", "meat"
    location: (string-ascii 100),
    contact: (string-ascii 100),
    registration-date: uint,
    is-active: bool,
    total-ratings: uint,
    rating-sum: uint,
    markets-participated: uint
  }
)

;; Market applications from vendors
(define-map applications
  uint ;; application-id
  {
    vendor: principal,
    market-campaign-id: uint,
    requested-amount: uint,
    description: (string-ascii 500),
    status: (string-ascii 20), ;; "pending", "approved", "rejected"
    application-date: uint,
    decision-date: uint,
    votes-for: uint,
    votes-against: uint
  }
)

;; Vendor ratings and reviews
(define-map vendor-ratings
  { vendor: principal, rater: principal }
  {
    rating: uint, ;; 1-10 scale
    comment: (string-ascii 200),
    date: uint
  }
)

;; Track which vendors applied for which campaigns
(define-map vendor-applications
  { vendor: principal, campaign-id: uint }
  bool
)

;; Market participation history
(define-map market-participation
  { vendor: principal, campaign-id: uint }
  {
    amount-received: uint,
    participation-date: uint,
    performance-score: uint ;; 1-10 based on sales/community feedback
  }
)

;; ===== VENDOR REGISTRATION FUNCTIONS =====
;; Register as a new vendor
(define-public (register-vendor 
  (name (string-ascii 100))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (location (string-ascii 100))
  (contact (string-ascii 100))
  )
  (let (
    (vendor tx-sender)
  )
    (asserts! (var-get registry-active) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? vendors vendor)) ERR-ALREADY-EXISTS)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (> (len category) u0) ERR-INVALID-INPUT)
    
    (map-set vendors vendor {
      name: name,
      description: description,
      category: category,
      location: location,
      contact: contact,
      registration-date: stacks-block-height,
      is-active: true,
      total-ratings: u0,
      rating-sum: u0,
      markets-participated: u0
    })
    
    (var-set total-vendors (+ (var-get total-vendors) u1))
    (ok vendor)
  )
)

;; Update vendor profile
(define-public (update-vendor-profile
  (name (string-ascii 100))
  (description (string-ascii 500))
  (category (string-ascii 50))
  (location (string-ascii 100))
  (contact (string-ascii 100))
  )
  (let (
    (vendor tx-sender)
    (vendor-data (unwrap! (map-get? vendors vendor) ERR-NOT-FOUND))
  )
    (asserts! (get is-active vendor-data) ERR-INACTIVE-VENDOR)
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    
    (map-set vendors vendor
      (merge vendor-data {
        name: name,
        description: description,
        category: category,
        location: location,
        contact: contact
      })
    )
    (ok true)
  )
)

;; Deactivate vendor (self or owner)
(define-public (deactivate-vendor (vendor principal))
  (let (
    (vendor-data (unwrap! (map-get? vendors vendor) ERR-NOT-FOUND))
  )
    (asserts! (or (is-eq tx-sender vendor) (is-eq tx-sender CONTRACT-OWNER)) ERR-UNAUTHORIZED)
    
    (map-set vendors vendor
      (merge vendor-data { is-active: false })
    )
    (ok true)
  )
)

;; Reactivate vendor (owner only)
(define-public (reactivate-vendor (vendor principal))
  (let (
    (vendor-data (unwrap! (map-get? vendors vendor) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    
    (map-set vendors vendor
      (merge vendor-data { is-active: true })
    )
    (ok true)
  )
)

;; ===== APPLICATION FUNCTIONS =====
;; Apply for market participation
(define-public (apply-for-market
  (campaign-id uint)
  (requested-amount uint)
  (description (string-ascii 500))
  )
  (let (
    (vendor tx-sender)
    (vendor-data (unwrap! (map-get? vendors vendor) ERR-NOT-FOUND))
    (application-id (+ (var-get application-counter) u1))
  )
    (asserts! (get is-active vendor-data) ERR-INACTIVE-VENDOR)
    (asserts! (> requested-amount u0) ERR-INVALID-INPUT)
    (asserts! (> (len description) u0) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? vendor-applications { vendor: vendor, campaign-id: campaign-id })) ERR-APPLICATION-EXISTS)
    
    ;; Create application record
    (map-set applications application-id {
      vendor: vendor,
      market-campaign-id: campaign-id,
      requested-amount: requested-amount,
      description: description,
      status: "pending",
      application-date: stacks-block-height,
      decision-date: u0,
      votes-for: u0,
      votes-against: u0
    })
    
    ;; Mark vendor as having applied for this campaign
    (map-set vendor-applications { vendor: vendor, campaign-id: campaign-id } true)
    
    (var-set application-counter application-id)
    (ok application-id)
  )
)

;; Update application status (used by market-crowdfund contract)
(define-public (update-application-status
  (application-id uint)
  (status (string-ascii 20))
  (votes-for uint)
  (votes-against uint)
  )
  (let (
    (application (unwrap! (map-get? applications application-id) ERR-NOT-FOUND))
  )
    ;; Only contract owner or the market contract can update status
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    
    (map-set applications application-id
      (merge application {
        status: status,
        decision-date: stacks-block-height,
        votes-for: votes-for,
        votes-against: votes-against
      })
    )
    (ok true)
  )
)

;; ===== RATING AND REPUTATION FUNCTIONS =====
;; Rate a vendor (1-10 scale)
(define-public (rate-vendor
  (vendor principal)
  (rating uint)
  (comment (string-ascii 200))
  )
  (let (
    (rater tx-sender)
    (vendor-data (unwrap! (map-get? vendors vendor) ERR-NOT-FOUND))
  )
    (asserts! (get is-active vendor-data) ERR-INACTIVE-VENDOR)
    (asserts! (and (>= rating (var-get minimum-rating)) (<= rating (var-get maximum-rating))) ERR-INVALID-RATING)
    (asserts! (not (is-eq rater vendor)) ERR-UNAUTHORIZED) ;; Can't rate yourself
    
    ;; Check if already rated by this user
    (let (
      (existing-rating (map-get? vendor-ratings { vendor: vendor, rater: rater }))
    )
      (match existing-rating
        old-rating
        ;; Update existing rating
        (let (
          (old-rating-value (get rating old-rating))
          (new-rating-sum (+ (- (get rating-sum vendor-data) old-rating-value) rating))
        )
          (map-set vendor-ratings { vendor: vendor, rater: rater } {
            rating: rating,
            comment: comment,
            date: stacks-block-height
          })
          
          (map-set vendors vendor
            (merge vendor-data { rating-sum: new-rating-sum })
          )
        )
        ;; New rating
        (begin
          (map-set vendor-ratings { vendor: vendor, rater: rater } {
            rating: rating,
            comment: comment,
            date: stacks-block-height
          })
          
          (map-set vendors vendor
            (merge vendor-data {
              total-ratings: (+ (get total-ratings vendor-data) u1),
              rating-sum: (+ (get rating-sum vendor-data) rating)
            })
          )
        )
      )
    )
    (ok true)
  )
)

;; Record market participation
(define-public (record-participation
  (vendor principal)
  (campaign-id uint)
  (amount-received uint)
  (performance-score uint)
  )
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (and (>= performance-score u1) (<= performance-score u10)) ERR-INVALID-RATING)
    
    (let (
      (vendor-data (unwrap! (map-get? vendors vendor) ERR-NOT-FOUND))
    )
      (map-set market-participation
        { vendor: vendor, campaign-id: campaign-id }
        {
          amount-received: amount-received,
          participation-date: stacks-block-height,
          performance-score: performance-score
        }
      )
      
      ;; Update vendor's market participation count
      (map-set vendors vendor
        (merge vendor-data {
          markets-participated: (+ (get markets-participated vendor-data) u1)
        })
      )
      (ok true)
    )
  )
)

;; ===== ADMIN FUNCTIONS =====
;; Toggle registry status
(define-public (toggle-registry)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set registry-active (not (var-get registry-active)))
    (ok (var-get registry-active))
  )
)

;; ===== READ-ONLY FUNCTIONS =====
;; Get vendor profile
(define-read-only (get-vendor-profile (vendor principal))
  (map-get? vendors vendor)
)

;; Get vendor average rating
(define-read-only (get-vendor-rating (vendor principal))
  (match (map-get? vendors vendor)
    vendor-data
    (if (> (get total-ratings vendor-data) u0)
      (ok (/ (get rating-sum vendor-data) (get total-ratings vendor-data)))
      (ok u0)
    )
    ERR-NOT-FOUND
  )
)

;; Get application details
(define-read-only (get-application (application-id uint))
  (map-get? applications application-id)
)

;; Get vendor rating from specific rater
(define-read-only (get-rating (vendor principal) (rater principal))
  (map-get? vendor-ratings { vendor: vendor, rater: rater })
)

;; Check if vendor applied for campaign
(define-read-only (has-applied (vendor principal) (campaign-id uint))
  (default-to false (map-get? vendor-applications { vendor: vendor, campaign-id: campaign-id }))
)

;; Get market participation record
(define-read-only (get-participation (vendor principal) (campaign-id uint))
  (map-get? market-participation { vendor: vendor, campaign-id: campaign-id })
)

;; Get total number of vendors
(define-read-only (get-total-vendors)
  (var-get total-vendors)
)

;; Check if registry is active
(define-read-only (is-registry-active)
  (var-get registry-active)
)

;; Get application counter
(define-read-only (get-application-counter)
  (var-get application-counter)
)

;; Check if vendor is active
(define-read-only (is-vendor-active (vendor principal))
  (match (map-get? vendors vendor)
    vendor-data (get is-active vendor-data)
    false
  )
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

