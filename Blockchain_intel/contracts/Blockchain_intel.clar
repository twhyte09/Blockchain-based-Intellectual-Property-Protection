;; Blockchain-based Intellectual Property Protection Smart Contract


;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_IP_NOT_FOUND (err u101))
(define-constant ERR_IP_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_LICENSE (err u103))
(define-constant ERR_INSUFFICIENT_PAYMENT (err u104))
(define-constant ERR_LICENSE_EXPIRED (err u105))

;; Data Variables
(define-data-var next-ip-id uint u1)
(define-data-var registration-fee uint u1000000) ;; 1 STX in microSTX
(define-data-var current-timestamp uint u0) ;; Manual timestamp counter
(define-data-var transaction-counter uint u0) ;; Transaction counter for ordering

;; Data Maps
(define-map intellectual-properties 
    uint 
    {
        owner: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        ip-type: (string-ascii 20), ;; patent, trademark, copyright, etc.
        hash: (buff 32), ;; Hash of the IP content
        registration-timestamp: uint,
        transaction-id: uint,
        expiry-timestamp: (optional uint),
        is-active: bool
    }
)

(define-map ip-ownership 
    { ip-id: uint, owner: principal } 
    bool
)

(define-map ip-licenses 
    uint ;; license-id
    {
        ip-id: uint,
        licensee: principal,
        licensor: principal,
        license-type: (string-ascii 20), ;; exclusive, non-exclusive
        start-timestamp: uint,
        end-timestamp: uint,
        transaction-id: uint,
        royalty-rate: uint, ;; percentage * 100 (e.g., 500 = 5%)
        is-active: bool
    }
)

(define-map license-payments 
    { ip-id: uint, licensee: principal }
    { total-paid: uint, last-payment-timestamp: uint, payment-count: uint }
)

(define-map timestamp-records
    uint ;; transaction-id
    { timestamp: uint, tx-sender: principal, action: (string-ascii 50) }
)

(define-data-var next-license-id uint u1)

;; Private Functions
(define-private (is-ip-owner (ip-id uint) (user principal))
    (default-to false (map-get? ip-ownership { ip-id: ip-id, owner: user }))
)

(define-private (increment-timestamp)
    (let ((current-ts (var-get current-timestamp)))
        (var-set current-timestamp (+ current-ts u1))
        (+ current-ts u1)
    )
)

(define-private (get-next-transaction-id)
    (let ((current-tx-id (var-get transaction-counter)))
        (var-set transaction-counter (+ current-tx-id u1))
        (+ current-tx-id u1)
    )
)

(define-private (record-transaction (action (string-ascii 50)))
    (let ((tx-id (get-next-transaction-id))
          (timestamp (increment-timestamp)))
        (map-set timestamp-records tx-id
            { timestamp: timestamp, tx-sender: tx-sender, action: action }
        )
        tx-id
    )
)

;; Public Functions

;; Initialize contract (should be called once after deployment)
(define-public (initialize-contract (initial-timestamp uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (var-set current-timestamp initial-timestamp)
        (ok true)
    )
)
;; Register new intellectual property
(define-public (register-ip (title (string-ascii 100)) 
                           (description (string-ascii 500))
                           (ip-type (string-ascii 20))
                           (content-hash (buff 32))
                           (validity-duration (optional uint))) ;; duration in timestamp units
    (let 
        (
            (current-id (var-get next-ip-id))
            (tx-id (record-transaction "IP_REGISTRATION"))
            (current-ts (var-get current-timestamp))
            (expiry-ts (match validity-duration
                         some-duration (some (+ current-ts some-duration))
                         none
                       ))
        )
        ;; Check if payment is sufficient
        (asserts! (>= (stx-get-balance tx-sender) (var-get registration-fee)) ERR_INSUFFICIENT_PAYMENT)
        
        ;; Transfer registration fee
        (try! (stx-transfer? (var-get registration-fee) tx-sender CONTRACT_OWNER))
        
        ;; Store IP information
        (map-set intellectual-properties current-id
            {
                owner: tx-sender,
                title: title,
                description: description,
                ip-type: ip-type,
                hash: content-hash,
                registration-timestamp: current-ts,
                transaction-id: tx-id,
                expiry-timestamp: expiry-ts,
                is-active: true
            }
        )
        
        ;; Set ownership
        (map-set ip-ownership { ip-id: current-id, owner: tx-sender } true)
        
        ;; Increment next ID
        (var-set next-ip-id (+ current-id u1))
        
        (ok current-id)
    )
)

;; Transfer IP ownership
(define-public (transfer-ip (ip-id uint) (new-owner principal))
    (let 
        (
            (ip-data (unwrap! (map-get? intellectual-properties ip-id) ERR_IP_NOT_FOUND))
            (tx-id (record-transaction "IP_TRANSFER"))
        )
        ;; Check if sender is current owner
        (asserts! (is-ip-owner ip-id tx-sender) ERR_NOT_AUTHORIZED)
        
        ;; Remove old ownership
        (map-delete ip-ownership { ip-id: ip-id, owner: tx-sender })
        
        ;; Set new ownership
        (map-set ip-ownership { ip-id: ip-id, owner: new-owner } true)
        
        ;; Update IP record
        (map-set intellectual-properties ip-id
            (merge ip-data { owner: new-owner })
        )
        
        (ok true)
    )
)

;; Create license for IP
(define-public (create-license (ip-id uint)
                              (licensee principal)
                              (license-type (string-ascii 20))
                              (license-duration uint) ;; duration in timestamp units
                              (royalty-rate uint))
    (let 
        (
            (license-id (var-get next-license-id))
            (ip-data (unwrap! (map-get? intellectual-properties ip-id) ERR_IP_NOT_FOUND))
            (tx-id (record-transaction "LICENSE_CREATION"))
            (current-ts (var-get current-timestamp))
            (end-ts (+ current-ts license-duration))
        )
        ;; Check if sender is IP owner
        (asserts! (is-ip-owner ip-id tx-sender) ERR_NOT_AUTHORIZED)
        
        ;; Check if IP is active
        (asserts! (get is-active ip-data) ERR_INVALID_LICENSE)
        
        ;; Create license
        (map-set ip-licenses license-id
            {
                ip-id: ip-id,
                licensee: licensee,
                licensor: tx-sender,
                license-type: license-type,
                start-timestamp: current-ts,
                end-timestamp: end-ts,
                transaction-id: tx-id,
                royalty-rate: royalty-rate,
                is-active: true
            }
        )
        
        ;; Initialize payment tracking
        (map-set license-payments { ip-id: ip-id, licensee: licensee }
            { total-paid: u0, last-payment-timestamp: current-ts, payment-count: u0 }
        )
        
        ;; Increment license ID
        (var-set next-license-id (+ license-id u1))
        
        (ok license-id)
    )
)

;; Pay royalty for licensed IP
(define-public (pay-royalty (ip-id uint) (amount uint))
    (let 
        (
            (ip-data (unwrap! (map-get? intellectual-properties ip-id) ERR_IP_NOT_FOUND))
            (payment-data (default-to { total-paid: u0, last-payment-timestamp: u0, payment-count: u0 } 
                          (map-get? license-payments { ip-id: ip-id, licensee: tx-sender })))
            (tx-id (record-transaction "ROYALTY_PAYMENT"))
            (current-ts (var-get current-timestamp))
        )
        ;; Transfer payment to IP owner
        (try! (stx-transfer? amount tx-sender (get owner ip-data)))
        
        ;; Update payment record
        (map-set license-payments { ip-id: ip-id, licensee: tx-sender }
            {
                total-paid: (+ (get total-paid payment-data) amount),
                last-payment-timestamp: current-ts,
                payment-count: (+ (get payment-count payment-data) u1)
            }
        )
        
        (ok true)
    )
)

;; Revoke license
(define-public (revoke-license (license-id uint))
    (let 
        (
            (license-data (unwrap! (map-get? ip-licenses license-id) ERR_INVALID_LICENSE))
            (tx-id (record-transaction "LICENSE_REVOCATION"))
        )
        ;; Check if sender is licensor
        (asserts! (is-eq tx-sender (get licensor license-data)) ERR_NOT_AUTHORIZED)
        
        ;; Deactivate license
        (map-set ip-licenses license-id
            (merge license-data { is-active: false })
        )
        
        (ok true)
    )
)

;; Deactivate IP (mark as inactive)
(define-public (deactivate-ip (ip-id uint))
    (let 
        (
            (ip-data (unwrap! (map-get? intellectual-properties ip-id) ERR_IP_NOT_FOUND))
            (tx-id (record-transaction "IP_DEACTIVATION"))
        )
        ;; Check if sender is IP owner
        (asserts! (is-ip-owner ip-id tx-sender) ERR_NOT_AUTHORIZED)
        
        ;; Deactivate IP
        (map-set intellectual-properties ip-id
            (merge ip-data { is-active: false })
        )
        
        (ok true)
    )
)

;; Update timestamp (can be called by anyone to advance time)
(define-public (advance-timestamp (increment uint))
    (let ((current-ts (var-get current-timestamp)))
        (var-set current-timestamp (+ current-ts increment))
        (ok (+ current-ts increment))
    )
)

;; Read-only functions

;; Get IP information
(define-read-only (get-ip-info (ip-id uint))
    (map-get? intellectual-properties ip-id)
)

;; Check IP ownership
(define-read-only (check-ip-ownership (ip-id uint) (user principal))
    (is-ip-owner ip-id user)
)

;; Get license information
(define-read-only (get-license-info (license-id uint))
    (map-get? ip-licenses license-id)
)

;; Verify IP authenticity by hash
(define-read-only (verify-ip-hash (ip-id uint) (content-hash (buff 32)))
    (match (map-get? intellectual-properties ip-id)
        ip-data (is-eq (get hash ip-data) content-hash)
        false
    )
)

;; Check if license is valid (based on timestamps)
(define-read-only (is-license-valid (license-id uint))
    (match (map-get? ip-licenses license-id)
        license-data (and 
                       (get is-active license-data)
                       (<= (var-get current-timestamp) (get end-timestamp license-data))
                     )
        false
    )
)

;; Get payment history for a licensee
(define-read-only (get-payment-info (ip-id uint) (licensee principal))
    (map-get? license-payments { ip-id: ip-id, licensee: licensee })
)

;; Get current registration fee
(define-read-only (get-registration-fee)
    (var-get registration-fee)
)

;; Get current timestamp
(define-read-only (get-current-timestamp)
    (var-get current-timestamp)
)

;; Get transaction record
(define-read-only (get-transaction-record (tx-id uint))
    (map-get? timestamp-records tx-id)
)

;; Check if IP has expired
(define-read-only (is-ip-expired (ip-id uint))
    (match (map-get? intellectual-properties ip-id)
        ip-data (match (get expiry-timestamp ip-data)
                   some-expiry (> (var-get current-timestamp) some-expiry)
                   false
                 )
        false
    )
)

;; Administrative functions (only contract owner)

;; Update registration fee
(define-public (update-registration-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (var-set registration-fee new-fee)
        (ok true)
    )
)

;; Emergency IP status change (only contract owner)
(define-public (emergency-ip-status (ip-id uint) (new-status bool))
    (let 
        (
            (ip-data (unwrap! (map-get? intellectual-properties ip-id) ERR_IP_NOT_FOUND))
            (tx-id (record-transaction "EMERGENCY_STATUS_CHANGE"))
        )
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        
        (map-set intellectual-properties ip-id
            (merge ip-data { is-active: new-status })
        )
        
        (ok true)
    )
)

;; Batch update timestamp (admin function for time management)
(define-public (admin-set-timestamp (new-timestamp uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (var-set current-timestamp new-timestamp)
        (ok true)
    )
)