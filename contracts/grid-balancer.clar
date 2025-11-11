;; Decentralized Energy Grid Balancing Marketplace
;; Grid Balancer Contract
;; Matches energy supply and demand, settles transactions, manages RECs, and optimizes grid stability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-not-found (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-insufficient-balance (err u104))
(define-constant err-already-exists (err u105))
(define-constant err-listing-expired (err u106))
(define-constant err-listing-unavailable (err u107))
(define-constant err-invalid-status (err u108))

;; Participant types
(define-constant participant-prosumer u1)
(define-constant participant-consumer u2)
(define-constant participant-operator u3)

;; Listing status
(define-constant status-active u1)
(define-constant status-matched u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Variables
(define-data-var participant-nonce uint u0)
(define-data-var listing-nonce uint u0)
(define-data-var trade-nonce uint u0)
(define-data-var certificate-nonce uint u0)

;; Data Maps

;; Participant registry
(define-map participants
  { participant-id: uint }
  {
    owner: principal,
    participant-type: uint,
    location: (string-ascii 100),
    capacity-kwh: uint,
    active: bool,
    reputation-score: uint,
    registered-at: uint
  }
)

;; Energy listings
(define-map energy-listings
  { listing-id: uint }
  {
    participant-id: uint,
    energy-kwh: uint,
    price-per-kwh: uint,
    available-from: uint,
    available-until: uint,
    is-renewable: bool,
    location: (string-ascii 100),
    status: uint,
    created-at: uint
  }
)

;; Trades
(define-map trades
  { trade-id: uint }
  {
    listing-id: uint,
    seller-id: uint,
    buyer-id: uint,
    energy-kwh: uint,
    price-total: uint,
    executed-at: uint,
    settled: bool
  }
)

;; Renewable Energy Certificates (RECs)
(define-map certificates
  { certificate-id: uint }
  {
    trade-id: uint,
    energy-kwh: uint,
    issued-to: uint,
    issued-by: principal,
    vintage: uint,
    retired: bool
  }
)

;; Grid balancing contributions
(define-map balancing-contributions
  { participant-id: uint }
  {
    total-energy-provided: uint,
    total-energy-consumed: uint,
    balancing-score: uint,
    rewards-earned: uint
  }
)

;; Participant balances
(define-map participant-balances
  { participant-id: uint }
  { balance: uint }
)

;; Owner to participant mapping
(define-map owner-to-participant
  { owner: principal }
  { participant-id: uint }
)

;; Public Functions

;; Register as a participant
(define-public (register-participant
  (participant-type uint)
  (location (string-ascii 100))
  (capacity-kwh uint))
  (let
    (
      (participant-id (+ (var-get participant-nonce) u1))
    )
    (asserts! (is-none (map-get? owner-to-participant { owner: tx-sender })) err-already-exists)
    (asserts! (or (is-eq participant-type participant-prosumer)
                  (is-eq participant-type participant-consumer)
                  (is-eq participant-type participant-operator)) err-invalid-amount)
    
    (map-set participants
      { participant-id: participant-id }
      {
        owner: tx-sender,
        participant-type: participant-type,
        location: location,
        capacity-kwh: capacity-kwh,
        active: true,
        reputation-score: u100,
        registered-at: stacks-block-height
      }
    )
    
    (map-set owner-to-participant
      { owner: tx-sender }
      { participant-id: participant-id }
    )
    
    (map-set participant-balances
      { participant-id: participant-id }
      { balance: u0 }
    )
    
    (map-set balancing-contributions
      { participant-id: participant-id }
      {
        total-energy-provided: u0,
        total-energy-consumed: u0,
        balancing-score: u0,
        rewards-earned: u0
      }
    )
    
    (var-set participant-nonce participant-id)
    (ok participant-id)
  )
)

;; Create energy listing
(define-public (create-listing
  (energy-kwh uint)
  (price-per-kwh uint)
  (available-from uint)
  (available-until uint)
  (is-renewable bool))
  (let
    (
      (listing-id (+ (var-get listing-nonce) u1))
      (participant-info (unwrap! (get-participant-by-owner tx-sender) err-not-authorized))
      (participant-id (get participant-id participant-info))
      (participant-data (unwrap! (map-get? participants { participant-id: participant-id }) err-not-found))
    )
    (asserts! (get active participant-data) err-not-authorized)
    (asserts! (> energy-kwh u0) err-invalid-amount)
    (asserts! (> price-per-kwh u0) err-invalid-amount)
    (asserts! (< available-from available-until) err-invalid-amount)
    
    (map-set energy-listings
      { listing-id: listing-id }
      {
        participant-id: participant-id,
        energy-kwh: energy-kwh,
        price-per-kwh: price-per-kwh,
        available-from: available-from,
        available-until: available-until,
        is-renewable: is-renewable,
        location: (get location participant-data),
        status: status-active,
        created-at: stacks-block-height
      }
    )
    
    (var-set listing-nonce listing-id)
    (ok listing-id)
  )
)

;; Execute trade (match buyer with listing)
(define-public (execute-trade (listing-id uint) (energy-kwh uint))
  (let
    (
      (trade-id (+ (var-get trade-nonce) u1))
      (listing (unwrap! (map-get? energy-listings { listing-id: listing-id }) err-not-found))
      (buyer-info (unwrap! (get-participant-by-owner tx-sender) err-not-authorized))
      (buyer-id (get participant-id buyer-info))
      (seller-id (get participant-id listing))
      (price-total (* energy-kwh (get price-per-kwh listing)))
      (buyer-balance (get-participant-balance buyer-id))
    )
    (asserts! (is-eq (get status listing) status-active) err-listing-unavailable)
    (asserts! (<= energy-kwh (get energy-kwh listing)) err-invalid-amount)
    (asserts! (>= buyer-balance price-total) err-insufficient-balance)
    (asserts! (not (is-eq buyer-id seller-id)) err-not-authorized)
    
    ;; Transfer payment
    (unwrap-panic (transfer-balance buyer-id seller-id price-total))
    
    ;; Create trade record
    (map-set trades
      { trade-id: trade-id }
      {
        listing-id: listing-id,
        seller-id: seller-id,
        buyer-id: buyer-id,
        energy-kwh: energy-kwh,
        price-total: price-total,
        executed-at: stacks-block-height,
        settled: true
      }
    )
    
    ;; Update listing
    (if (is-eq energy-kwh (get energy-kwh listing))
      (map-set energy-listings
        { listing-id: listing-id }
        (merge listing { status: status-completed })
      )
      (map-set energy-listings
        { listing-id: listing-id }
        (merge listing { energy-kwh: (- (get energy-kwh listing) energy-kwh) })
      )
    )
    
    ;; Update balancing contributions
    (unwrap-panic (update-balancing-contribution seller-id energy-kwh true))
    (unwrap-panic (update-balancing-contribution buyer-id energy-kwh false))
    
    ;; Issue REC if renewable
    (if (get is-renewable listing)
      (unwrap-panic (issue-certificate trade-id energy-kwh buyer-id))
      u0
    )
    
    (var-set trade-nonce trade-id)
    (ok trade-id)
  )
)

;; Issue renewable energy certificate
(define-private (issue-certificate (trade-id uint) (energy-kwh uint) (issued-to uint))
  (let
    (
      (certificate-id (+ (var-get certificate-nonce) u1))
    )
    (map-set certificates
      { certificate-id: certificate-id }
      {
        trade-id: trade-id,
        energy-kwh: energy-kwh,
        issued-to: issued-to,
        issued-by: contract-owner,
        vintage: stacks-block-height,
        retired: false
      }
    )
    (var-set certificate-nonce certificate-id)
    (ok certificate-id)
  )
)

;; Retire renewable energy certificate
(define-public (retire-certificate (certificate-id uint))
  (let
    (
      (certificate (unwrap! (map-get? certificates { certificate-id: certificate-id }) err-not-found))
      (participant-info (unwrap! (get-participant-by-owner tx-sender) err-not-authorized))
      (participant-id (get participant-id participant-info))
    )
    (asserts! (is-eq (get issued-to certificate) participant-id) err-not-authorized)
    (asserts! (not (get retired certificate)) err-invalid-status)
    
    (map-set certificates
      { certificate-id: certificate-id }
      (merge certificate { retired: true })
    )
    (ok true)
  )
)

;; Cancel listing
(define-public (cancel-listing (listing-id uint))
  (let
    (
      (listing (unwrap! (map-get? energy-listings { listing-id: listing-id }) err-not-found))
      (participant-info (unwrap! (get-participant-by-owner tx-sender) err-not-authorized))
      (participant-id (get participant-id participant-info))
    )
    (asserts! (is-eq (get participant-id listing) participant-id) err-not-authorized)
    (asserts! (is-eq (get status listing) status-active) err-invalid-status)
    
    (map-set energy-listings
      { listing-id: listing-id }
      (merge listing { status: status-cancelled })
    )
    (ok true)
  )
)

;; Deposit funds
(define-public (deposit (amount uint))
  (let
    (
      (participant-info (unwrap! (get-participant-by-owner tx-sender) err-not-authorized))
      (participant-id (get participant-id participant-info))
      (current-balance (get-participant-balance participant-id))
    )
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set participant-balances
      { participant-id: participant-id }
      { balance: (+ current-balance amount) }
    )
    (ok true)
  )
)

;; Withdraw funds
(define-public (withdraw (amount uint))
  (let
    (
      (participant-info (unwrap! (get-participant-by-owner tx-sender) err-not-authorized))
      (participant-id (get participant-id participant-info))
      (current-balance (get-participant-balance participant-id))
    )
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= current-balance amount) err-insufficient-balance)
    
    (map-set participant-balances
      { participant-id: participant-id }
      { balance: (- current-balance amount) }
    )
    (ok true)
  )
)

;; Private helper functions

;; Transfer balance between participants
(define-private (transfer-balance (from uint) (to uint) (amount uint))
  (let
    (
      (from-balance (get-participant-balance from))
      (to-balance (get-participant-balance to))
    )
    (map-set participant-balances
      { participant-id: from }
      { balance: (- from-balance amount) }
    )
    (map-set participant-balances
      { participant-id: to }
      { balance: (+ to-balance amount) }
    )
    (ok true)
  )
)

;; Update balancing contribution
(define-private (update-balancing-contribution (participant-id uint) (energy-kwh uint) (is-provider bool))
  (let
    (
      (contribution (default-to
        { total-energy-provided: u0, total-energy-consumed: u0, balancing-score: u0, rewards-earned: u0 }
        (map-get? balancing-contributions { participant-id: participant-id })))
    )
    (if is-provider
      (map-set balancing-contributions
        { participant-id: participant-id }
        (merge contribution {
          total-energy-provided: (+ (get total-energy-provided contribution) energy-kwh),
          balancing-score: (+ (get balancing-score contribution) (/ energy-kwh u10))
        })
      )
      (map-set balancing-contributions
        { participant-id: participant-id }
        (merge contribution {
          total-energy-consumed: (+ (get total-energy-consumed contribution) energy-kwh)
        })
      )
    )
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-participant (participant-id uint))
  (map-get? participants { participant-id: participant-id })
)

(define-read-only (get-participant-by-owner (owner principal))
  (match (map-get? owner-to-participant { owner: owner })
    entry (ok entry)
    err-not-found
  )
)

(define-read-only (get-listing (listing-id uint))
  (map-get? energy-listings { listing-id: listing-id })
)

(define-read-only (get-trade (trade-id uint))
  (map-get? trades { trade-id: trade-id })
)

(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

(define-read-only (get-participant-balance (participant-id uint))
  (default-to u0 (get balance (map-get? participant-balances { participant-id: participant-id })))
)

(define-read-only (get-balancing-contribution (participant-id uint))
  (map-get? balancing-contributions { participant-id: participant-id })
)

(define-read-only (get-participant-nonce)
  (var-get participant-nonce)
)

(define-read-only (get-listing-nonce)
  (var-get listing-nonce)
)

(define-read-only (get-trade-nonce)
  (var-get trade-nonce)
)

(define-read-only (get-certificate-nonce)
  (var-get certificate-nonce)
)

;; title: grid-balancer
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

