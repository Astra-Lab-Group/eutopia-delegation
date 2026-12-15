;;; eutopia-subagent — a registry of providers, and the children they start.
;;;
;;; Written from docs/reference/subagent.md. The registry owns two things and delegates the
;;; third: which providers are mounted, which children exist and who owns them, and what a
;;; child starts with — that last one is the provider's, because it is what `spawn` and
;;; `fork` differ in.
;;;
;;; Reclamation is the creating effect's revert. The handle `subagent-handle` returns is
;;; that revert; `unload-agent!` is what the effect cascade calls when a parent goes away,
;;; and it exists so that no caller has to remember a shutdown call.

(define-module (eutopia subagent)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (ice-9 format)
  #:use-module (eutopia service)
  #:use-module (eutopia cordis)
  #:export (component-provides component-version
            subagent-effect-body subagent-service
            make-subagent-registry subagent-registry?
            register-provider! register-answerer!
            start-subagent! subagent-tools subagent-task subagent-parent
            subagent-live? subagent-value subagent-agent subagent-handle
            reclaim! unload-agent! request-approval!))

;; ---------------------------------------------------------------------------
;; The registry
;; ---------------------------------------------------------------------------

(define-record-type <registry>
  (make-registry providers children answerer counter)
  subagent-registry?
  (providers registry-providers set-registry-providers!)
  (children  registry-children  set-registry-children!)
  (answerer  registry-answerer  set-registry-answerer!)
  (counter   registry-counter   set-registry-counter!))

;; Every registry is remembered so that unloading a parent can find the children it started
;; without the parent itself holding a registry handle. The list is bookkeeping, not state a
;; consumer reads: a registry answers the same questions with or without it.
(define *registries* '())

(define (make-subagent-registry)
  "A fresh registry: no providers, no children."
  (let ((registry (make-registry '() '() #f 0)))
    (set! *registries* (cons registry *registries*))
    registry))

(define (register-provider! registry name start)
  "Mount START under NAME. A second registration of the same name replaces the first."
  (unless (procedure? start)
    (error "subagent: a provider's start must be a procedure" start))
  (set-registry-providers! registry
                           (acons name start
                                  (remove (lambda (p) (eq? (car p) name))
                                          (registry-providers registry))))
  registry)

(define (register-answerer! registry answerer)
  "Record who answers an approval request. The registry does not decide approvals; it holds
   the procedure a deployment wired in."
  (unless (procedure? answerer)
    (error "subagent: an answerer must be a procedure" answerer))
  (set-registry-answerer! registry answerer)
  registry)

(define (next-id registry)
  (let ((n (+ 1 (registry-counter registry))))
    (set-registry-counter! registry n)
    (format #f "subagent-~a" n)))

;; ---------------------------------------------------------------------------
;; A child
;; ---------------------------------------------------------------------------

(define-record-type <subagent>
  (make-subagent id provider task tools parent value registry live? unresolved)
  subagent?
  (id         subagent-id)
  (provider   subagent-provider)
  (task       subagent-task)
  (tools      subagent-tools)
  (parent     subagent-parent)
  (value      subagent-value)
  (registry   subagent-registry)
  (live?      subagent-live? set-subagent-live?!)
  (unresolved subagent-unresolved set-subagent-unresolved!))

(define (field alist key)
  "KEY's value in ALIST. Both a dotted pair and a two-element list name the same thing."
  (let ((p (and (list? alist) (assq key (filter pair? alist)))))
    (cond ((not p) #f)
          ((not (pair? (cdr p))) (cdr p))
          ((null? (cddr p)) (cadr p))
          (else (cdr p)))))

;; A provider that owns a resource returns `(child (value ...) (stop <procedure>))`. The
;; handle calls that procedure, so reclaiming a child in another process ends the process
;; rather than only forgetting it. A provider with no resource returns its value directly.
(define (child-mark? v) (and (pair? v) (eq? (car v) 'child)))

(define (child-value-of v)
  (if (child-mark? v) (field (cdr v) 'value) v))

(define (child-stop-of v)
  (and (child-mark? v) (field (cdr v) 'stop)))

(define (narrow-tools requested parent-tools)
  "The tools a child may call: at most what its creator could call, and never the asking
   tool — asking is a conversation with a person, and a tool does not hold one."
  (let* ((allowed (if parent-tools
                      (filter (lambda (t) (memq t parent-tools))
                              (or requested parent-tools))
                      (or requested '()))))
    (remove (lambda (t) (eq? t 'ask_user_question)) allowed)))

(define* (start-subagent! registry provider task
                          #:key (parent #f) (tools '()) (parent-tools #f)
                          (needs-question #f))
  "Start one child through the provider named PROVIDER. The child's tools are narrowed here,
   so no provider can widen what its caller could do; what the child starts with is the
   provider's business."
  (let ((start (assq-ref (registry-providers registry) provider)))
    (unless start
      (throw 'subagent-no-provider provider))
    (let* ((allowed (narrow-tools tools parent-tools))
           (value (start parent task allowed))
           (child (make-subagent (next-id registry) provider task allowed
                                 parent value registry #t needs-question)))
      (set-registry-children! registry (cons child (registry-children registry)))
      child)))

(define (subagent-agent child)
  "The child as an agent: it carries the deployment's identity, and no identity of its own."
  (let ((parent (subagent-parent child)))
    (list 'agent
          (cons 'name (and parent (field parent 'name)))
          (cons 'role (and parent (field parent 'role)))
          (cons 'own-identity #f))))

(define (subagent-handle child)
  "The creating effect's revert, as a procedure. Calling it ends the child; calling it twice
   is a no-op, because a revert that could run twice would be a second rule about lifetime."
  (lambda ()
    (when (subagent-live? child)
      (set-subagent-live?! child #f)
      (let ((stop (child-stop-of (subagent-value child))))
        (when stop (stop))))
    #t))

(define (reclaim! child)
  "End the child through its handle."
  ((subagent-handle child)))

(define (unload-agent! parent)
  "Every child PARENT started is reclaimed. This is what the effect cascade calls; a caller
   never has to remember a separate shutdown."
  (let ((reclaimed 0))
    (for-each
     (lambda (registry)
       (for-each (lambda (child)
                   (when (and (subagent-live? child)
                              (eq? (subagent-parent child) parent))
                     (reclaim! child)
                     (set! reclaimed (+ reclaimed 1))))
                 (registry-children registry)))
     *registries*)
    reclaimed))

(define (request-approval! child question)
  "An approval request reaches the child's direct creator, not the root of a tree; the
   registry's answerer is what a deployment wired for that conversation."
  (let* ((registry (subagent-registry child))
         (answerer (registry-answerer registry))
         (creator (subagent-parent child)))
    (if answerer
        (answerer creator question)
        (list 'unanswered question))))

;; ---------------------------------------------------------------------------
;; The component
;; ---------------------------------------------------------------------------

(define (component-provides) '(eutopia-subagent))
(define (component-version) "0.1.0")

(define (subagent-service)
  "What a consumer of this component may call."
  (list 'service
        (cons 'make-registry make-subagent-registry)
        (cons 'register-provider! register-provider!)
        (cons 'register-answerer! register-answerer!)
        (cons 'start start-subagent!)
        (cons 'reclaim! reclaim!)
        (cons 'unload-agent! unload-agent!)
        (cons 'tools subagent-tools)
        (cons 'live? subagent-live?)))

(define (subagent-effect-body ctx config)
  "The component's effect body. The kernel calls it as `(body instance-ctx config)`."
  (ctx-provide ctx 'eutopia-subagent (subagent-service)))
