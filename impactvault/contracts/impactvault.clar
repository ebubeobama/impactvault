;; Impact Vault - Milestone-Based Crowdfunding with Stakeholder Governance
;; A production-ready smart contract for transparent project funding with milestone verification

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-already-exists (err u204))
(define-constant err-campaign-closed (err u205))
(define-constant err-campaign-active (err u206))
(define-constant err-goal-not-met (err u207))
(define-constant err-milestone-incomplete (err u208))
(define-constant err-already-voted (err u209))
(define-constant err-voting-ended (err u210))
(define-constant err-voting-active (err u211))
(define-constant err-insufficient-funds (err u212))
(define-constant err-invalid-milestone (err u213))
(define-constant err-refund-unavailable (err u214))
(define-constant err-invalid-percentage (err u215))

;; Platform fee (2% = 200 basis points)
(define-constant platform-fee-bp u200)
(define-constant basis-points u10000)

;; Voting duration (approximately 1 week in blocks, ~10 min per block)
(define-constant voting-duration u1008)

;; Data Variables
(define-data-var campaign-nonce uint u0)
(define-data-var total-campaigns uint u0)
(define-data-var total-funds-raised uint u0)
(define-data-var platform-treasury uint u0)

;; Campaign Structure
(define-map campaigns
    uint
    {
        creator: principal,
        title: (string-utf8 100),
        description: (string-utf8 500),
        funding-goal: uint,
        total-raised: uint,
        total-milestones: uint,
        current-milestone: uint,
        status: (string-ascii 20),
        created-at: uint,
        deadline: uint,
        category: (string-ascii 30)
    }
)

;; Milestone Structure
(define-map milestones
    { campaign-id: uint, milestone-id: uint }
    {
        description: (string-utf8 300),
        funding-percentage: uint,
        required-votes: uint,
        yes-votes: uint,
        no-votes: uint,
        status: (string-ascii 20),
        voting-deadline: uint,
        completion-evidence: (optional (string-utf8 200)),
        funds-released: bool
    }
)

;; Backer Contributions
(define-map contributions
    { campaign-id: uint, backer: principal }
    {
        amount: uint,
        contributed-at: uint,
        refunded: bool,
        voting-power: uint
    }
)

;; Milestone Voting Records
(define-map votes
    { campaign-id: uint, milestone-id: uint, voter: principal }
    {
        vote: bool,
        voted-at: uint,
        voting-power: uint
    }
)

;; Campaign Backers List (for iteration)
(define-map campaign-backer-exists
    { campaign-id: uint, backer: principal }
    bool
)

;; Campaign Statistics
(define-map campaign-stats
    uint
    {
        total-backers: uint,
        total-votes-cast: uint,
        milestones-completed: uint,
        funds-released: uint
    }
)

;; Read-Only Functions

(define-read-only (get-campaign (campaign-id uint))
    (ok (map-get? campaigns campaign-id))
)

(define-read-only (get-milestone (campaign-id uint) (milestone-id uint))
    (ok (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }))
)

(define-read-only (get-contribution (campaign-id uint) (backer principal))
    (ok (map-get? contributions { campaign-id: campaign-id, backer: backer }))
)

(define-read-only (get-vote (campaign-id uint) (milestone-id uint) (voter principal))
    (ok (map-get? votes { campaign-id: campaign-id, milestone-id: milestone-id, voter: voter }))
)

(define-read-only (get-campaign-stats (campaign-id uint))
    (ok (map-get? campaign-stats campaign-id))
)

(define-read-only (get-platform-stats)
    (ok {
        total-campaigns: (var-get total-campaigns),
        total-funds-raised: (var-get total-funds-raised),
        platform-treasury: (var-get platform-treasury)
    })
)

(define-read-only (calculate-voting-power (campaign-id uint) (backer principal))
    (let (
        (contribution (map-get? contributions { campaign-id: campaign-id, backer: backer }))
    )
        (ok (match contribution
            contrib (get amount contrib)
            u0
        ))
    )
)

(define-read-only (is-milestone-approved (campaign-id uint) (milestone-id uint))
    (let (
        (milestone-data (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }))
    )
        (ok (match milestone-data
            ms (> (get yes-votes ms) (get no-votes ms))
            false
        ))
    )
)

;; Public Functions

;; Create a new campaign with milestones
(define-public (create-campaign 
    (title (string-utf8 100))
    (description (string-utf8 500))
    (funding-goal uint)
    (duration-blocks uint)
    (category (string-ascii 30))
    (milestone-count uint))
    (let (
        (campaign-id (+ (var-get campaign-nonce) u1))
        (deadline (+ stacks-block-height duration-blocks))
    )
        (asserts! (> funding-goal u0) err-invalid-amount)
        (asserts! (> duration-blocks u0) err-invalid-amount)
        (asserts! (and (> milestone-count u0) (<= milestone-count u10)) err-invalid-milestone)
        
        ;; Create campaign
        (map-set campaigns campaign-id {
            creator: tx-sender,
            title: title,
            description: description,
            funding-goal: funding-goal,
            total-raised: u0,
            total-milestones: milestone-count,
            current-milestone: u0,
            status: "active",
            created-at: stacks-block-height,
            deadline: deadline,
            category: category
        })
        
        ;; Initialize campaign stats
        (map-set campaign-stats campaign-id {
            total-backers: u0,
            total-votes-cast: u0,
            milestones-completed: u0,
            funds-released: u0
        })
        
        ;; Update global state
        (var-set campaign-nonce campaign-id)
        (var-set total-campaigns (+ (var-get total-campaigns) u1))
        
        (ok campaign-id)
    )
)

;; Add milestone details to campaign
(define-public (add-milestone
    (campaign-id uint)
    (milestone-id uint)
    (description (string-utf8 300))
    (funding-percentage uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        (existing-milestone (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }))
    )
        (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
        (asserts! (is-eq (get status campaign) "active") err-campaign-closed)
        (asserts! (is-none existing-milestone) err-already-exists)
        (asserts! (and (> milestone-id u0) (<= milestone-id (get total-milestones campaign))) err-invalid-milestone)
        (asserts! (and (> funding-percentage u0) (<= funding-percentage u100)) err-invalid-percentage)
        
        (map-set milestones
            { campaign-id: campaign-id, milestone-id: milestone-id }
            {
                description: description,
                funding-percentage: funding-percentage,
                required-votes: u0,
                yes-votes: u0,
                no-votes: u0,
                status: "pending",
                voting-deadline: u0,
                completion-evidence: none,
                funds-released: false
            }
        )
        
        (ok true)
    )
)

;; Contribute to a campaign
(define-public (contribute (campaign-id uint) (amount uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        (existing-contribution (map-get? contributions { campaign-id: campaign-id, backer: tx-sender }))
        (stats (unwrap! (map-get? campaign-stats campaign-id) err-not-found))
        (new-total (+ (get total-raised campaign) amount))
    )
        (asserts! (is-eq (get status campaign) "active") err-campaign-closed)
        (asserts! (<= stacks-block-height (get deadline campaign)) err-campaign-closed)
        (asserts! (> amount u0) err-invalid-amount)
        
        ;; Transfer funds to contract
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Update or create contribution record
        (match existing-contribution
            contrib
            (map-set contributions
                { campaign-id: campaign-id, backer: tx-sender }
                (merge contrib {
                    amount: (+ (get amount contrib) amount),
                    voting-power: (+ (get voting-power contrib) amount)
                })
            )
            (begin
                (map-set contributions
                    { campaign-id: campaign-id, backer: tx-sender }
                    {
                        amount: amount,
                        contributed-at: stacks-block-height,
                        refunded: false,
                        voting-power: amount
                    }
                )
                ;; Mark backer as existing
                (map-set campaign-backer-exists
                    { campaign-id: campaign-id, backer: tx-sender }
                    true
                )
                ;; Increment backer count
                (map-set campaign-stats campaign-id
                    (merge stats { total-backers: (+ (get total-backers stats) u1) })
                )
            )
        )
        
        ;; Update campaign totals
        (map-set campaigns campaign-id
            (merge campaign { total-raised: new-total })
        )
        
        ;; Update global funds raised
        (var-set total-funds-raised (+ (var-get total-funds-raised) amount))
        
        (ok true)
    )
)

;; Finalize campaign after deadline
(define-public (finalize-campaign (campaign-id uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
    )
        (asserts! (is-eq (get status campaign) "active") err-campaign-closed)
        (asserts! (> stacks-block-height (get deadline campaign)) err-campaign-active)
        
        (if (>= (get total-raised campaign) (get funding-goal campaign))
            ;; Goal met - campaign successful
            (begin
                (map-set campaigns campaign-id
                    (merge campaign { status: "funded" })
                )
                (ok "funded")
            )
            ;; Goal not met - enable refunds
            (begin
                (map-set campaigns campaign-id
                    (merge campaign { status: "failed" })
                )
                (ok "failed")
            )
        )
    )
)

;; Submit milestone completion evidence
(define-public (submit-milestone-completion
    (campaign-id uint)
    (milestone-id uint)
    (evidence (string-utf8 200)))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        (milestone (unwrap! (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }) err-not-found))
        (voting-deadline (+ stacks-block-height voting-duration))
    )
        (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
        (asserts! (is-eq (get status campaign) "funded") err-campaign-closed)
        (asserts! (is-eq (get status milestone) "pending") err-milestone-incomplete)
        (asserts! (is-eq (+ (get current-milestone campaign) u1) milestone-id) err-invalid-milestone)
        
        ;; Update milestone with evidence and start voting
        (map-set milestones
            { campaign-id: campaign-id, milestone-id: milestone-id }
            (merge milestone {
                completion-evidence: (some evidence),
                status: "voting",
                voting-deadline: voting-deadline,
                required-votes: (get total-raised campaign)
            })
        )
        
        (ok true)
    )
)

;; Vote on milestone completion
(define-public (vote-milestone (campaign-id uint) (milestone-id uint) (approve bool))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        (milestone (unwrap! (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }) err-not-found))
        (contribution (unwrap! (map-get? contributions { campaign-id: campaign-id, backer: tx-sender }) err-unauthorized))
        (existing-vote (map-get? votes { campaign-id: campaign-id, milestone-id: milestone-id, voter: tx-sender }))
        (voting-power (get voting-power contribution))
        (stats (unwrap! (map-get? campaign-stats campaign-id) err-not-found))
    )
        (asserts! (is-eq (get status milestone) "voting") err-voting-ended)
        (asserts! (<= stacks-block-height (get voting-deadline milestone)) err-voting-ended)
        (asserts! (is-none existing-vote) err-already-voted)
        (asserts! (not (get refunded contribution)) err-unauthorized)
        
        ;; Record vote
        (map-set votes
            { campaign-id: campaign-id, milestone-id: milestone-id, voter: tx-sender }
            {
                vote: approve,
                voted-at: stacks-block-height,
                voting-power: voting-power
            }
        )
        
        ;; Update milestone vote counts
        (map-set milestones
            { campaign-id: campaign-id, milestone-id: milestone-id }
            (merge milestone {
                yes-votes: (if approve (+ (get yes-votes milestone) voting-power) (get yes-votes milestone)),
                no-votes: (if approve (get no-votes milestone) (+ (get no-votes milestone) voting-power))
            })
        )
        
        ;; Update stats
        (map-set campaign-stats campaign-id
            (merge stats { total-votes-cast: (+ (get total-votes-cast stats) u1) })
        )
        
        (ok true)
    )
)

;; Finalize milestone voting and release funds
(define-public (finalize-milestone (campaign-id uint) (milestone-id uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        (milestone (unwrap! (map-get? milestones { campaign-id: campaign-id, milestone-id: milestone-id }) err-not-found))
        (stats (unwrap! (map-get? campaign-stats campaign-id) err-not-found))
        (total-raised (get total-raised campaign))
        (funding-percentage (get funding-percentage milestone))
        (release-amount (/ (* total-raised funding-percentage) u100))
        (platform-fee (/ (* release-amount platform-fee-bp) basis-points))
        (creator-amount (- release-amount platform-fee))
    )
        (asserts! (is-eq (get status milestone) "voting") err-voting-ended)
        (asserts! (> stacks-block-height (get voting-deadline milestone)) err-voting-active)
        (asserts! (not (get funds-released milestone)) err-milestone-incomplete)
        
        ;; Check if milestone approved (yes votes > no votes)
        (if (> (get yes-votes milestone) (get no-votes milestone))
            (begin
                ;; Milestone approved - release funds
                (try! (as-contract (stx-transfer? creator-amount tx-sender (get creator campaign))))
                (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
                
                ;; Update milestone status
                (map-set milestones
                    { campaign-id: campaign-id, milestone-id: milestone-id }
                    (merge milestone {
                        status: "approved",
                        funds-released: true
                    })
                )
                
                ;; Update campaign milestone progress
                (map-set campaigns campaign-id
                    (merge campaign {
                        current-milestone: milestone-id
                    })
                )
                
                ;; Update stats
                (map-set campaign-stats campaign-id
                    (merge stats {
                        milestones-completed: (+ (get milestones-completed stats) u1),
                        funds-released: (+ (get funds-released stats) creator-amount)
                    })
                )
                
                ;; Update platform treasury
                (var-set platform-treasury (+ (var-get platform-treasury) platform-fee))
                
                (ok "approved")
            )
            (begin
                ;; Milestone rejected
                (map-set milestones
                    { campaign-id: campaign-id, milestone-id: milestone-id }
                    (merge milestone { status: "rejected" })
                )
                (ok "rejected")
            )
        )
    )
)

;; Request refund for failed campaign
(define-public (request-refund (campaign-id uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
        (contribution (unwrap! (map-get? contributions { campaign-id: campaign-id, backer: tx-sender }) err-not-found))
        (refund-amount (get amount contribution))
    )
        (asserts! (is-eq (get status campaign) "failed") err-refund-unavailable)
        (asserts! (not (get refunded contribution)) err-refund-unavailable)
        (asserts! (> refund-amount u0) err-invalid-amount)
        
        ;; Transfer refund
        (try! (as-contract (stx-transfer? refund-amount tx-sender tx-sender)))

        (map-set contributions
            { campaign-id: campaign-id, backer: tx-sender }
            (merge contribution { refunded: true })
        )
        
        (ok true)
    )
)

;; Emergency pause campaign (creator only)
(define-public (pause-campaign (campaign-id uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
        (asserts! (is-eq (get status campaign) "active") err-campaign-closed)
        
        (map-set campaigns campaign-id
            (merge campaign { status: "paused" })
        )
        
        (ok true)
    )
)

;; Resume paused campaign
(define-public (resume-campaign (campaign-id uint))
    (let (
        (campaign (unwrap! (map-get? campaigns campaign-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get creator campaign)) err-unauthorized)
        (asserts! (is-eq (get status campaign) "paused") err-campaign-closed)
        (asserts! (<= stacks-block-height (get deadline campaign)) err-campaign-closed)
        
        (map-set campaigns campaign-id
            (merge campaign { status: "active" })
        )
        
        (ok true)
    )
)

;; Withdraw platform fees (owner only)
(define-public (withdraw-platform-fees (amount uint))
    (let (
        (treasury-balance (var-get platform-treasury))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= amount treasury-balance) err-insufficient-funds)
        (asserts! (> amount u0) err-invalid-amount)
        
        (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
        (var-set platform-treasury (- treasury-balance amount))
        
        (ok true)
    )
)