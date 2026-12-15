;;; eutopia-constellation — a registry of instances.
;;;
;;; Written from docs/reference/constellation.md.
;;;
;;; The registry holds rows and answers lookups. It does not reach an endpoint, judge a role, or
;;; decide whether a request may be made: those are three other components' work, and a registry
;;; that grew them would be the place every permission question is answered by accident.

(define-module (eutopia constellation)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (eutopia cordis)
  #:export (component-provides component-version constellation-service constellation-effect-body
            fresh-constellation constellation-register! constellation-lookup
            constellation-rows constellation-forget-unreachable! register-deliverer!
            registry? registry-name registry-endpoint registry-role
            registry-grants registry-permitted?
            a2a-endpoint endpoint? endpoint-kind endpoint-address))

;; ---------------------------------------------------------------------------
;; An endpoint
;; ---------------------------------------------------------------------------

(define-record-type <endpoint>
  (make-endpoint kind address)
  endpoint?
  (kind endpoint-kind)
  (address endpoint-address))

(define (a2a-endpoint address)
  "Where an instance's A2A surface answers."
  (make-endpoint 'a2a address))

;; ---------------------------------------------------------------------------
;; A row
;; ---------------------------------------------------------------------------

(define-record-type <registry-row>
  (make-registry-row name endpoint role)
  registry?
  (name registry-name)
  (endpoint registry-endpoint)
  (role registry-role))

;; "A role is recorded, not enforced." These two answer what the registry actually knows, which
;; is nothing about permission: the query exists so that a caller asking it gets an answer rather
;; than a guess.
(define (registry-grants row) #f)
(define (registry-permitted? row who) #f)

;; ---------------------------------------------------------------------------
;; The registry
;; ---------------------------------------------------------------------------

(define (fresh-constellation)
  (vector 'constellation '() #f))

(define (constellation-rows c)
  "Every row, in registration order."
  (reverse (vector-ref c 1)))

(define (register-deliverer! c deliver)
  "Record how a deployment would deliver a message. The registry does not call it: delivery is
   `eutopia-protocol-a2a`'s work, and this function exists so that a deployment wires it once
   rather than each caller."
  (vector-set! c 2 deliver)
  c)

(define (constellation-register! c name endpoint role)
  "Register an instance. The same name again replaces its row: the registry is a view of the
   deployment as it is now, not a log of what it once was."
  (let ((row (make-registry-row name endpoint role)))
    (vector-set! c 1
                 (cons row
                       (remove (lambda (r) (equal? (registry-name r) name))
                               (vector-ref c 1))))
    row))

(define (constellation-lookup c name)
  "The row for NAME, or #f. A lookup is a fact about the registry, not about reachability or
   permission."
  (find (lambda (r) (equal? (registry-name r) name)) (vector-ref c 1)))

(define (constellation-forget-unreachable! c)
  "Nothing is forgotten. A registered instance that does not answer is a fact about the
   deployment, discovered when a request is sent rather than by the registry probing — and a row
   that vanished because a probe failed would hide the deployment's shape exactly when part of it
   is down."
  c)


;; ---------------------------------------------------------------------------
;; The component
;; ---------------------------------------------------------------------------

(define (component-provides) '(eutopia-constellation))
(define (component-version) "0.1.0")

(define (constellation-service c)
  "What a consumer of this component may call, over the registry C."
  (list 'service
        (cons 'register! (lambda (name endpoint role)
                           (constellation-register! c name endpoint role)))
        (cons 'lookup (lambda (name) (constellation-lookup c name)))
        (cons 'rows (lambda () (constellation-rows c)))
        (cons 'forget-unreachable! (lambda () (constellation-forget-unreachable! c)))
        (cons 'register-deliverer! (lambda (deliver) (register-deliverer! c deliver)))))

(define (constellation-effect-body ctx config)
  "The component's effect body. The kernel calls it as `(body instance-ctx config)`."
  (ctx-provide ctx 'eutopia-constellation (constellation-service (fresh-constellation))))
