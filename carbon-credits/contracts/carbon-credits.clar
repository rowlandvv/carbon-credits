;; Carbon Credits - Decentralized Carbon Offset Trading Platform
;; A production-ready smart contract for transparent carbon credit management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-PARAMS (err u103))
(define-constant ERR-INSUFFICIENT-BALANCE (err u104))
(define-constant ERR-PAUSED (err u105))
(define-constant ERR-PROJECT-NOT-VERIFIED (err u106))
(define-constant ERR-EXPIRED (err u107))
(define-constant ERR-NOT-FOR-SALE (err u108))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u109))
(define-constant ERR-TRANSFER-FAILED (err u110))

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var project-nonce uint u0)
(define-data-var listing-nonce uint u0)
(define-data-var platform-fee-basis-points uint u250) ;; 2.5%
(define-data-var accumulated-fees uint u0)
(define-data-var total-carbon-offset uint u0) ;; In micro-tons (1 ton = 1,000,000 units)
(define-data-var minimum-listing-price uint u1000000) ;; 1 STX minimum

;; Data Maps

;; User Credit Balances (in micro-tons)
(define-map credit-balances principal uint)

;; Carbon Offset Projects
(define-map projects
  uint
  {
    owner: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    location: (string-ascii 100),
    project-type: (string-ascii 50),
    total-capacity: uint,
    credits-issued: uint,
    verified: bool,
    verifier: (optional principal),
    created-at: uint,
    verified-at: (optional uint),
    is-active: bool,
    metadata-uri: (optional (string-ascii 256))
  }
)

;; Authorized Verifiers
(define-map verifiers principal bool)

;; Credit Retirement Records
(define-map retirement-records
  { user: principal, retirement-id: uint }
  {
    amount: uint,
    project-id: uint,
    retired-at: uint,
    reason: (string-ascii 200)
  }
)

(define-map user-retirement-count principal uint)

;; Marketplace Listings
(define-map listings
  uint
  {
    seller: principal,
    amount: uint,
    price-per-credit: uint,
    total-price: uint,
    created-at: uint,
    expires-at: uint,
    is-active: bool
  }
)

;; User Statistics
(define-map user-stats
  principal
  {
    credits-purchased: uint,
    credits-sold: uint,
    credits-retired: uint,
    total-spent: uint,
    total-earned: uint
  }
)

;; Project Minting History
(define-map minting-records
  { project-id: uint, batch-id: uint }
  {
    amount: uint,
    recipient: principal,
    minted-at: uint,
    verifier: principal
  }
)

(define-map project-batch-count uint uint)

;; Private Functions

(define-private (is-paused)
  (var-get contract-paused)
)

(define-private (check-not-paused)
  (if (is-paused)
    ERR-PAUSED
    (ok true)
  )
)

(define-private (is-verifier (account principal))
  (default-to false (map-get? verifiers account))
)

(define-private (is-contract-owner (account principal))
  (is-eq account contract-owner)
)

(define-private (increment-project-nonce)
  (let ((current (var-get project-nonce)))
    (var-set project-nonce (+ current u1))
    current
  )
)

(define-private (increment-listing-nonce)
  (let ((current (var-get listing-nonce)))
    (var-set listing-nonce (+ current u1))
    current
  )
)

(define-private (get-balance (user principal))
  (default-to u0 (map-get? credit-balances user))
)

(define-private (set-balance (user principal) (amount uint))
  (map-set credit-balances user amount)
)

(define-private (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-basis-points)) u10000)
)

(define-private (update-user-stats-purchase (user principal) (amount uint) (cost uint))
  (let
    (
      (stats (default-to 
        { credits-purchased: u0, credits-sold: u0, credits-retired: u0, total-spent: u0, total-earned: u0 }
        (map-get? user-stats user)
      ))
    )
    (map-set user-stats user {
      credits-purchased: (+ (get credits-purchased stats) amount),
      credits-sold: (get credits-sold stats),
      credits-retired: (get credits-retired stats),
      total-spent: (+ (get total-spent stats) cost),
      total-earned: (get total-earned stats)
    })
  )
)

(define-private (update-user-stats-sale (user principal) (amount uint) (earnings uint))
  (let
    (
      (stats (default-to 
        { credits-purchased: u0, credits-sold: u0, credits-retired: u0, total-spent: u0, total-earned: u0 }
        (map-get? user-stats user)
      ))
    )
    (map-set user-stats user {
      credits-purchased: (get credits-purchased stats),
      credits-sold: (+ (get credits-sold stats) amount),
      credits-retired: (get credits-retired stats),
      total-spent: (get total-spent stats),
      total-earned: (+ (get total-earned stats) earnings)
    })
  )
)

(define-private (update-user-stats-retirement (user principal) (amount uint))
  (let
    (
      (stats (default-to 
        { credits-purchased: u0, credits-sold: u0, credits-retired: u0, total-spent: u0, total-earned: u0 }
        (map-get? user-stats user)
      ))
    )
    (map-set user-stats user {
      credits-purchased: (get credits-purchased stats),
      credits-sold: (get credits-sold stats),
      credits-retired: (+ (get credits-retired stats) amount),
      total-spent: (get total-spent stats),
      total-earned: (get total-earned stats)
    })
  )
)

;; Public Functions - Project Management

(define-public (register-project 
  (name (string-ascii 100))
  (description (string-ascii 500))
  (location (string-ascii 100))
  (project-type (string-ascii 50))
  (total-capacity uint)
  (metadata-uri (optional (string-ascii 256))))
  (let
    (
      (project-id (increment-project-nonce))
    )
    (asserts! (> total-capacity u0) ERR-INVALID-PARAMS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    (map-set projects project-id {
      owner: tx-sender,
      name: name,
      description: description,
      location: location,
      project-type: project-type,
      total-capacity: total-capacity,
      credits-issued: u0,
      verified: false,
      verifier: none,
      created-at: stacks-block-height,
      verified-at: none,
      is-active: true,
      metadata-uri: metadata-uri
    })
    
    (ok project-id)
  )
)

(define-public (verify-project (project-id uint))
  (let
    (
      (project (unwrap! (map-get? projects project-id) ERR-NOT-FOUND))
    )
    (asserts! (is-verifier tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (get verified project)) ERR-ALREADY-EXISTS)
    (try! (check-not-paused))
    
    (map-set projects project-id (merge project {
      verified: true,
      verifier: (some tx-sender),
      verified-at: (some stacks-block-height)
    }))
    
    (ok true)
  )
)

(define-public (update-project-status (project-id uint) (is-active bool))
  (let
    (
      (project (unwrap! (map-get? projects project-id) ERR-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get owner project)) (is-contract-owner tx-sender)) ERR-NOT-AUTHORIZED)
    (try! (check-not-paused))
    
    (map-set projects project-id (merge project { is-active: is-active }))
    (ok true)
  )
)

;; Public Functions - Verifier Management

(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-verifier verifier)) ERR-ALREADY-EXISTS)
    
    (map-set verifiers verifier true)
    (ok true)
  )
)

(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-verifier verifier) ERR-NOT-FOUND)
    
    (map-delete verifiers verifier)
    (ok true)
  )
)

;; Public Functions - Credit Operations

(define-public (mint-credits (project-id uint) (amount uint) (recipient principal))
  (let
    (
      (project (unwrap! (map-get? projects project-id) ERR-NOT-FOUND))
      (new-issued (+ (get credits-issued project) amount))
      (batch-id (default-to u0 (map-get? project-batch-count project-id)))
    )
    (asserts! (is-verifier tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (get verified project) ERR-PROJECT-NOT-VERIFIED)
    (asserts! (get is-active project) ERR-INVALID-PARAMS)
    (asserts! (<= new-issued (get total-capacity project)) ERR-INVALID-PARAMS)
    (asserts! (> amount u0) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    ;; Update project
    (map-set projects project-id (merge project { credits-issued: new-issued }))
    
    ;; Update recipient balance
    (set-balance recipient (+ (get-balance recipient) amount))
    
    ;; Record minting
    (map-set minting-records { project-id: project-id, batch-id: batch-id }
      {
        amount: amount,
        recipient: recipient,
        minted-at: stacks-block-height,
        verifier: tx-sender
      }
    )
    
    (map-set project-batch-count project-id (+ batch-id u1))
    
    (ok amount)
  )
)

(define-public (retire-credits (amount uint) (project-id uint) (reason (string-ascii 200)))
  (let
    (
      (user-balance (get-balance tx-sender))
      (retirement-id (default-to u0 (map-get? user-retirement-count tx-sender)))
    )
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    ;; Deduct credits
    (set-balance tx-sender (- user-balance amount))
    
    ;; Record retirement
    (map-set retirement-records { user: tx-sender, retirement-id: retirement-id }
      {
        amount: amount,
        project-id: project-id,
        retired-at: stacks-block-height,
        reason: reason
      }
    )
    
    (map-set user-retirement-count tx-sender (+ retirement-id u1))
    
    ;; Update global offset
    (var-set total-carbon-offset (+ (var-get total-carbon-offset) amount))
    
    ;; Update user stats
    (update-user-stats-retirement tx-sender amount)
    
    (ok true)
  )
)

(define-public (transfer-credits (amount uint) (recipient principal))
  (let
    (
      (sender-balance (get-balance tx-sender))
    )
    (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-PARAMS)
    (asserts! (not (is-eq tx-sender recipient)) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    (set-balance tx-sender (- sender-balance amount))
    (set-balance recipient (+ (get-balance recipient) amount))
    
    (ok true)
  )
)

;; Public Functions - Marketplace

(define-public (list-credits-for-sale (amount uint) (price-per-credit uint) (duration uint))
  (let
    (
      (user-balance (get-balance tx-sender))
      (listing-id (increment-listing-nonce))
      (total-price (* amount price-per-credit))
      (expires-at (+ stacks-block-height duration))
    )
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (> amount u0) ERR-INVALID-PARAMS)
    (asserts! (>= price-per-credit (var-get minimum-listing-price)) ERR-INVALID-PARAMS)
    (asserts! (> duration u0) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    ;; Lock credits
    (set-balance tx-sender (- user-balance amount))
    
    (map-set listings listing-id {
      seller: tx-sender,
      amount: amount,
      price-per-credit: price-per-credit,
      total-price: total-price,
      created-at: stacks-block-height,
      expires-at: expires-at,
      is-active: true
    })
    
    (ok listing-id)
  )
)

(define-public (update-listing-price (listing-id uint) (new-price-per-credit uint))
  (let
    (
      (listing (unwrap! (map-get? listings listing-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get seller listing)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active listing) ERR-NOT-FOR-SALE)
    (asserts! (<= stacks-block-height (get expires-at listing)) ERR-EXPIRED)
    (asserts! (>= new-price-per-credit (var-get minimum-listing-price)) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    (map-set listings listing-id (merge listing {
      price-per-credit: new-price-per-credit,
      total-price: (* (get amount listing) new-price-per-credit)
    }))
    
    (ok true)
  )
)

(define-public (cancel-listing (listing-id uint))
  (let
    (
      (listing (unwrap! (map-get? listings listing-id) ERR-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get seller listing)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active listing) ERR-NOT-FOR-SALE)
    (try! (check-not-paused))
    
    ;; Return credits to seller
    (set-balance tx-sender (+ (get-balance tx-sender) (get amount listing)))
    
    (map-set listings listing-id (merge listing { is-active: false }))
    
    (ok true)
  )
)

(define-public (purchase-credits (listing-id uint) (amount uint))
  (let
    (
      (listing (unwrap! (map-get? listings listing-id) ERR-NOT-FOUND))
      (cost (* amount (get price-per-credit listing)))
      (platform-fee (calculate-platform-fee cost))
      (seller-payment (- cost platform-fee))
    )
    (asserts! (get is-active listing) ERR-NOT-FOR-SALE)
    (asserts! (<= stacks-block-height (get expires-at listing)) ERR-EXPIRED)
    (asserts! (<= amount (get amount listing)) ERR-INVALID-PARAMS)
    (asserts! (> amount u0) ERR-INVALID-PARAMS)
    (try! (check-not-paused))
    
    ;; Transfer payment
    (try! (stx-transfer? cost tx-sender (get seller listing)))
    
    ;; Deduct platform fee
    (try! (stx-transfer? platform-fee (get seller listing) (as-contract tx-sender)))
    (var-set accumulated-fees (+ (var-get accumulated-fees) platform-fee))
    
    ;; Transfer credits to buyer
    (set-balance tx-sender (+ (get-balance tx-sender) amount))
    
    ;; Update listing
    (if (is-eq amount (get amount listing))
      (map-set listings listing-id (merge listing { is-active: false, amount: u0 }))
      (map-set listings listing-id (merge listing { 
        amount: (- (get amount listing) amount),
        total-price: (* (- (get amount listing) amount) (get price-per-credit listing))
      }))
    )
    
    ;; Update stats
    (update-user-stats-purchase tx-sender amount cost)
    (update-user-stats-sale (get seller listing) amount seller-payment)
    
    (ok true)
  )
)

(define-public (batch-purchase (listing-ids (list 10 uint)))
  (begin
    (try! (check-not-paused))
    (ok (map purchase-single-listing listing-ids))
  )
)

(define-private (purchase-single-listing (listing-id uint))
  (match (purchase-credits listing-id u1)
    success true
    error false
  )
)

;; Public Functions - Administration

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

(define-public (update-platform-fee (new-fee-basis-points uint))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee-basis-points u1000) ERR-INVALID-PARAMS) ;; Max 10%
    (var-set platform-fee-basis-points new-fee-basis-points)
    (ok true)
  )
)

(define-public (update-minimum-price (new-minimum uint))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (> new-minimum u0) ERR-INVALID-PARAMS)
    (var-set minimum-listing-price new-minimum)
    (ok true)
  )
)

(define-public (withdraw-fees (amount uint))
  (let
    (
      (available-fees (var-get accumulated-fees))
    )
    (asserts! (is-contract-owner tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (<= amount available-fees) ERR-INSUFFICIENT-BALANCE)
    
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (var-set accumulated-fees (- available-fees amount))
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-credit-balance (user principal))
  (ok (get-balance user))
)

(define-read-only (get-project-details (project-id uint))
  (ok (map-get? projects project-id))
)

(define-read-only (get-listing (listing-id uint))
  (ok (map-get? listings listing-id))
)

(define-read-only (get-user-statistics (user principal))
  (ok (map-get? user-stats user))
)

(define-read-only (get-retirement-record (user principal) (retirement-id uint))
  (ok (map-get? retirement-records { user: user, retirement-id: retirement-id }))
)

(define-read-only (get-minting-record (project-id uint) (batch-id uint))
  (ok (map-get? minting-records { project-id: project-id, batch-id: batch-id }))
)

(define-read-only (get-total-carbon-offset)
  (ok (var-get total-carbon-offset))
)

(define-read-only (is-verifier-active (account principal))
  (ok (is-verifier account))
)

(define-read-only (get-contract-status)
  (ok {
    paused: (is-paused),
    total-projects: (var-get project-nonce),
    total-listings: (var-get listing-nonce),
    platform-fee: (var-get platform-fee-basis-points),
    accumulated-fees: (var-get accumulated-fees),
    total-carbon-offset: (var-get total-carbon-offset),
    minimum-listing-price: (var-get minimum-listing-price)
  })
)

(define-read-only (calculate-purchase-cost (listing-id uint) (amount uint))
  (match (map-get? listings listing-id)
    listing
      (let
        (
          (cost (* amount (get price-per-credit listing)))
          (fee (calculate-platform-fee cost))
        )
        (ok {
          total-cost: cost,
          platform-fee: fee,
          seller-receives: (- cost fee)
        })
      )
    ERR-NOT-FOUND
  )
)

(define-read-only (get-user-retirement-count (user principal))
  (ok (default-to u0 (map-get? user-retirement-count user)))
)

(define-read-only (get-project-batch-count (project-id uint))
  (ok (default-to u0 (map-get? project-batch-count project-id)))
)