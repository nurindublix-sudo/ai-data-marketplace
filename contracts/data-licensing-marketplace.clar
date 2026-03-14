;; AI Data Licensing Marketplace Contract
;; A decentralized platform for monetizing and tracking dataset usage
;; Enables data providers to license their datasets and track usage analytics

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INSUFFICIENT_FUNDS (err u103))
(define-constant ERR_INVALID_LICENSE (err u104))
(define-constant ERR_USAGE_LIMIT_EXCEEDED (err u105))
(define-constant ERR_INVALID_INPUT (err u106))

;; License types
(define-constant LICENSE_BASIC u1)
(define-constant LICENSE_PREMIUM u2)
(define-constant LICENSE_ENTERPRISE u3)

;; Platform fee (5%)
(define-constant PLATFORM_FEE_PERCENTAGE u5)

;; Data Variables
(define-data-var next-dataset-id uint u1)
(define-data-var next-license-id uint u1)
(define-data-var platform-earnings uint u0)

;; Dataset structure
(define-map datasets uint {
    provider: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    data-url: (string-ascii 200),
    basic-price: uint,
    premium-price: uint,
    enterprise-price: uint,
    total-downloads: uint,
    total-earnings: uint,
    is-active: bool,
    created-at: uint
})

;; License structure
(define-map licenses uint {
    dataset-id: uint,
    licensee: principal,
    license-type: uint,
    price-paid: uint,
    usage-limit: uint,
    usage-count: uint,
    expires-at: uint,
    is-active: bool,
    purchased-at: uint
})

;; Usage tracking
(define-map usage-logs uint {
    dataset-id: uint,
    license-id: uint,
    user: principal,
    timestamp: uint,
    usage-type: (string-ascii 50)
})

;; Provider earnings
(define-map provider-earnings principal uint)

;; Provider datasets mapping
(define-map provider-datasets principal (list 100 uint))

;; User licenses mapping
(define-map user-licenses principal (list 100 uint))

;; Private Functions

;; Calculate platform fee
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM_FEE_PERCENTAGE) u100)
)

;; Get license limits based on type
(define-private (get-license-limits (license-type uint))
    (if (is-eq license-type LICENSE_BASIC)
        u100
        (if (is-eq license-type LICENSE_PREMIUM)
            u1000
            u999999  ;; Enterprise unlimited
        )
    )
)

;; Get license duration based on type (in blocks)
(define-private (get-license-duration (license-type uint))
    (if (is-eq license-type LICENSE_BASIC)
        u52560   ;; ~1 year
        (if (is-eq license-type LICENSE_PREMIUM)
            u105120  ;; ~2 years
            u262800  ;; ~5 years for enterprise
        )
    )
)

;; Validate dataset input
(define-private (validate-dataset-input (title (string-ascii 100)) (description (string-ascii 500)) (category (string-ascii 50)))
    (and 
        (> (len title) u0)
        (> (len description) u0)
        (> (len category) u0)
    )
)

;; Update provider dataset list
(define-private (update-provider-datasets (provider principal) (dataset-id uint))
    (let (
        (current-list (default-to (list) (map-get? provider-datasets provider)))
        (updated-list (unwrap! (as-max-len? (append current-list dataset-id) u100) ERR_INVALID_INPUT))
    )
        (map-set provider-datasets provider updated-list)
        (ok true)
    )
)

;; Update user license list
(define-private (update-user-licenses (user principal) (license-id uint))
    (let (
        (current-list (default-to (list) (map-get? user-licenses user)))
        (updated-list (unwrap! (as-max-len? (append current-list license-id) u100) ERR_INVALID_INPUT))
    )
        (map-set user-licenses user updated-list)
        (ok true)
    )
)

;; Public Functions

;; Register a new dataset
(define-public (register-dataset 
    (title (string-ascii 100))
    (description (string-ascii 500))
    (category (string-ascii 50))
    (data-url (string-ascii 200))
    (basic-price uint)
    (premium-price uint)
    (enterprise-price uint)
)
    (let (
        (dataset-id (var-get next-dataset-id))
    )
        (asserts! (validate-dataset-input title description category) ERR_INVALID_INPUT)
        (asserts! (and (> basic-price u0) (> premium-price u0) (> enterprise-price u0)) ERR_INVALID_INPUT)
        
        (map-set datasets dataset-id {
            provider: tx-sender,
            title: title,
            description: description,
            category: category,
            data-url: data-url,
            basic-price: basic-price,
            premium-price: premium-price,
            enterprise-price: enterprise-price,
            total-downloads: u0,
            total-earnings: u0,
            is-active: true,
            created-at: stacks-block-height
        })
        
        (try! (update-provider-datasets tx-sender dataset-id))
        (var-set next-dataset-id (+ dataset-id u1))
        
        (ok dataset-id)
    )
)

;; Purchase a license for a dataset
(define-public (purchase-license (dataset-id uint) (license-type uint))
    (let (
        (dataset (unwrap! (map-get? datasets dataset-id) ERR_NOT_FOUND))
        (license-id (var-get next-license-id))
        (price (if (is-eq license-type LICENSE_BASIC)
                  (get basic-price dataset)
                  (if (is-eq license-type LICENSE_PREMIUM)
                      (get premium-price dataset)
                      (get enterprise-price dataset)
                  )
               ))
        (platform-fee (calculate-platform-fee price))
        (provider-payment (- price platform-fee))
        (usage-limit (get-license-limits license-type))
        (duration (get-license-duration license-type))
    )
        (asserts! (get is-active dataset) ERR_INVALID_LICENSE)
        (asserts! (or (is-eq license-type LICENSE_BASIC) 
                     (is-eq license-type LICENSE_PREMIUM) 
                     (is-eq license-type LICENSE_ENTERPRISE)) ERR_INVALID_INPUT)
        
        ;; Transfer payment
        (try! (stx-transfer? price tx-sender (as-contract tx-sender)))
        
        ;; Create license
        (map-set licenses license-id {
            dataset-id: dataset-id,
            licensee: tx-sender,
            license-type: license-type,
            price-paid: price,
            usage-limit: usage-limit,
            usage-count: u0,
            expires-at: (+ stacks-block-height duration),
            is-active: true,
            purchased-at: stacks-block-height
        })
        
        ;; Update dataset earnings
        (map-set datasets dataset-id 
            (merge dataset {
                total-earnings: (+ (get total-earnings dataset) provider-payment)
            })
        )
        
        ;; Update provider earnings
        (let (
            (current-earnings (default-to u0 (map-get? provider-earnings (get provider dataset))))
        )
            (map-set provider-earnings (get provider dataset) (+ current-earnings provider-payment))
        )
        
        ;; Update platform earnings
        (var-set platform-earnings (+ (var-get platform-earnings) platform-fee))
        
        ;; Update user license list
        (try! (update-user-licenses tx-sender license-id))
        (var-set next-license-id (+ license-id u1))
        
        (ok license-id)
    )
)

;; Track dataset usage
(define-public (track-usage (license-id uint) (usage-type (string-ascii 50)))
    (let (
        (license (unwrap! (map-get? licenses license-id) ERR_NOT_FOUND))
        (dataset (unwrap! (map-get? datasets (get dataset-id license)) ERR_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender (get licensee license)) ERR_UNAUTHORIZED)
        (asserts! (get is-active license) ERR_INVALID_LICENSE)
        (asserts! (< stacks-block-height (get expires-at license)) ERR_INVALID_LICENSE)
        (asserts! (< (get usage-count license) (get usage-limit license)) ERR_USAGE_LIMIT_EXCEEDED)
        
        ;; Update usage count
        (map-set licenses license-id 
            (merge license {
                usage-count: (+ (get usage-count license) u1)
            })
        )
        
        ;; Update dataset download count
        (map-set datasets (get dataset-id license)
            (merge dataset {
                total-downloads: (+ (get total-downloads dataset) u1)
            })
        )
        
        ;; Log usage
        (map-set usage-logs stacks-block-height {
            dataset-id: (get dataset-id license),
            license-id: license-id,
            user: tx-sender,
            timestamp: stacks-block-height,
            usage-type: usage-type
        })
        
        (ok true)
    )
)

;; Withdraw earnings for data providers
(define-public (withdraw-earnings)
    (let (
        (earnings (default-to u0 (map-get? provider-earnings tx-sender)))
    )
        (asserts! (> earnings u0) ERR_INSUFFICIENT_FUNDS)
        
        (try! (as-contract (stx-transfer? earnings tx-sender tx-sender)))
        (map-set provider-earnings tx-sender u0)
        
        (ok earnings)
    )
)

;; Update dataset information (only by provider)
(define-public (update-dataset 
    (dataset-id uint)
    (title (string-ascii 100))
    (description (string-ascii 500))
    (basic-price uint)
    (premium-price uint)
    (enterprise-price uint)
    (is-active bool)
)
    (let (
        (dataset (unwrap! (map-get? datasets dataset-id) ERR_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender (get provider dataset)) ERR_UNAUTHORIZED)
        (asserts! (validate-dataset-input title description (get category dataset)) ERR_INVALID_INPUT)
        (asserts! (and (> basic-price u0) (> premium-price u0) (> enterprise-price u0)) ERR_INVALID_INPUT)
        
        (map-set datasets dataset-id 
            (merge dataset {
                title: title,
                description: description,
                basic-price: basic-price,
                premium-price: premium-price,
                enterprise-price: enterprise-price,
                is-active: is-active
            })
        )
        
        (ok true)
    )
)

;; Read-Only Functions

;; Get dataset information
(define-read-only (get-dataset-info (dataset-id uint))
    (map-get? datasets dataset-id)
)

;; Get license information
(define-read-only (get-license-info (license-id uint))
    (map-get? licenses license-id)
)

;; Get provider earnings
(define-read-only (get-provider-earnings (provider principal))
    (default-to u0 (map-get? provider-earnings provider))
)

;; Get datasets by provider
(define-read-only (get-provider-datasets (provider principal))
    (default-to (list) (map-get? provider-datasets provider))
)

;; Get user licenses
(define-read-only (get-user-licenses (user principal))
    (default-to (list) (map-get? user-licenses user))
)

;; Get usage statistics for a dataset
(define-read-only (get-dataset-stats (dataset-id uint))
    (let (
        (dataset (map-get? datasets dataset-id))
    )
        (match dataset
            dataset-data (ok {
                total-downloads: (get total-downloads dataset-data),
                total-earnings: (get total-earnings dataset-data),
                is-active: (get is-active dataset-data)
            })
            (err ERR_NOT_FOUND)
        )
    )
)

;; Check if license is valid and active
(define-read-only (is-license-valid (license-id uint))
    (let (
        (license (map-get? licenses license-id))
    )
        (match license
            license-data (and
                (get is-active license-data)
                (< stacks-block-height (get expires-at license-data))
                (< (get usage-count license-data) (get usage-limit license-data))
            )
            false
        )
    )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-datasets: (- (var-get next-dataset-id) u1),
        total-licenses: (- (var-get next-license-id) u1),
        platform-earnings: (var-get platform-earnings)
    }
)

