;;; eutopia-subagent — a registry of providers, and the children they start.
;;;
;;; Written from docs/reference/subagent.md. The registry owns two things and delegates the
;;; third: which providers are mounted, which children exist and which session owns them,
;;; and what a child starts with — that last one is the provider's, because it is what
;;; `spawn` and `fork` differ in.
;;;
;;; The parent is a session: the durable direct creator named in the child's record.
;;; Reclamation belongs to the component that owns the registry — the handle is the revert
;;; of the creating effect — so unloading the component runs its accumulator and ends the
;;; children without anybody having to remember a shutdown call.

(define-module (eutopia subagent)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-9)
  #:use-module (ice-9 format)
  #:use-module (eutopia service)
  #:use-module (eutopia cordis)
  #:use-module ((eutopia session) #:hide (id))
  #:use-module ((eutopia agent) #:hide (id))
  #:export (component-provides component-version
            subagent-effect-body subagent-service
            make-subagent-registry subagent-registry?
            register-provider! register-answerer!
            start-subagent! subagent-tools subagent-task subagent-parent
            subagent-live? subagent-value subagent-agent subagent-await
            subagent-result? subagent-result-id subagent-result-status
            subagent-result-answer subagent-result-unresolved-question
            subagent-handle reclaim! unload-session! request-approval!))

;; ---------------------------------------------------------------------------
;; The registry
;; ---------------------------------------------------------------------------

(define-record-type <registry>
  (make-registry providers children answerer counter identity)
  subagent-registry?
  (providers registry-providers set-registry-providers!)
  (children  registry-children  set-registry-children!)
  (answerer  registry-answerer  set-registry-answerer!)
  (counter   registry-counter   set-registry-counter!)
  (identity  registry-identity))

;; Every registry is remembered so that unloading a session can find the children it started
;; without the caller holding a registry handle. The list is bookkeeping, not state a
;; consumer reads.
(define *registries* '())

(define (field alist key)
  "KEY's value in ALIST. Both a dotted pair and a two-element list name the same thing."
  (let ((p (and (list? alist) (assq key (filter pair? alist)))))
    (cond ((not p) #f)
          ((not (pair? (cdr p))) (cdr p))
          ((null? (cddr p)) (cadr p))
          (else (cdr p)))))

(define* (make-subagent-registry . fields)
  "A fresh registry: no providers, no children. `(identity (name ...) (role ...))` is the
   deployment identity a child carries; a child has no identity of its own."
  (let ((registry (make-registry '() '() #f 0 (field fields 'identity))))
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

;; A provider that owns a resource returns `(child (value ...) (stop <procedure>)
;; (answer ...) (unresolved-question ...))`. The optional fields are read the same way; a
;; provider with no resource returns its value directly.
(define (child-mark? v) (and (pair? v) (eq? (car v) 'child)))

(define (child-value-of v)
  (if (child-mark? v) (field (cdr v) 'value) v))

(define (child-stop-of v)
  (and (child-mark? v) (field (cdr v) 'stop)))

(define (child-answer-of v)
  (and (child-mark? v) (field (cdr v) 'answer)))

(define (child-unresolved-of v)
  (and (child-mark? v) (field (cdr v) 'unresolved-question)))

(define (narrow-tools requested parent-tools)
  "The tools a child may call: at most what its creator could call, and never the asking
   tool — asking is a conversation with a person, and a tool does not hold one."
  (let* ((allowed (if parent-tools
                      (filter (lambda (t) (memq t parent-tools))
                              (or requested parent-tools))
                      (or requested '()))))
    (remove (lambda (t) (eq? t 'ask_user_question)) allowed)))

(define* (start-subagent! registry provider task
                          #:key (session #f) (tools '()) (parent-tools #f)
                          (needs-question #f))
  "Start one child through the provider named PROVIDER. SESSION is the durable direct
   creator the child's record names. The child's tools are narrowed here, so no provider
   can widen what its caller could do; what the child starts with is the provider's
   business."
  (let ((start (assq-ref (registry-providers registry) provider)))
    (unless start
      (throw 'subagent-no-provider provider))
    (let* ((allowed (narrow-tools tools parent-tools))
           (value (start session task allowed))
           (child (make-subagent (next-id registry) provider task allowed
                                 session value registry #t
                                 (or needs-question (child-unresolved-of value)))))
      (set-registry-children! registry (cons child (registry-children registry)))
      (record-subagent! child 'live)
      child)))

(define (identity-part identity key)
  (let ((inner (cond ((not (pair? identity)) '())
                     ((eq? (car identity) 'identity) (cdr identity))
                     (else identity))))
    (field inner key)))

(define (subagent-agent child)
  "The child as an agent: it carries the deployment's identity, and no identity of its own."
  (let* ((registry (subagent-registry child))
         (identity (registry-identity registry)))
    (list 'agent
          (cons 'name (identity-part identity 'name))
          (cons 'role (identity-part identity 'role))
          (cons 'own-identity #f))))

(define (subagent-handle child)
  "The creating effect's revert, as a procedure. Calling it ends the child; calling it twice
   is a no-op, because a revert that could run twice would be a second rule about lifetime."
  (lambda ()
    (when (subagent-live? child)
      (set-subagent-live?! child #f)
      (record-subagent! child 'reclaimed)
      (let ((stop (child-stop-of (subagent-value child))))
        (when stop (stop))))
    #t))

(define (reclaim! child)
  "End the child through its handle."
  ((subagent-handle child)))

;; session.md §Entries a component owns: a child's state belongs to the component that runs it,
;; and its session is the durable direct creator the record already names (subagent.md §The
;; parent is a session). It is recorded under the component's own namespace so the record keeps
;; it across a restart and the projection passes it over — the surface reads the child's state
;; without the model ever seeing it.
(define (record-subagent! child event)
  (let ((session (subagent-parent child)))
    (when session
      (session-append session
                      (session-entry (list 'kind (if (eq? event 'live)
                                                     'plugin:subagents/live
                                                     'plugin:subagents/reclaimed))
                                     (list 'content (list (list 'subagent (subagent-id child))
                                                          (list 'provider (subagent-provider child))
                                                          (list 'task (subagent-task child))))
                                     (list 'producer 'agent))))))

(define (reclaim-all! registry)
  "Reclaim every live child this registry started — the revert of the effect that started
   them, run when the component that owns the registry unloads."
  (for-each (lambda (child)
              (when (subagent-live? child) (reclaim! child)))
            (registry-children registry))
  #t)

(define (unload-session! session)
  "Every child SESSION started is reclaimed. This is what the effect cascade calls; a caller
   never has to remember a separate shutdown."
  (let ((reclaimed 0))
    (for-each
     (lambda (registry)
       (for-each (lambda (child)
                   (when (and (subagent-live? child)
                              (eq? (subagent-parent child) session))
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
;; Awaiting
;; ---------------------------------------------------------------------------

(define (subagent-await child)
  "The child's result. An answer it could not derive arrives as the unresolved question for
   the creator to ask."
  (let ((answer (child-answer-of (subagent-value child))))
    (list 'subagent-result
          (list 'id (subagent-id child))
          (list 'status (cond ((not (subagent-live? child)) 'reclaimed)
                              (answer 'complete)
                              (else 'running)))
          (list 'answer answer)
          (list 'unresolved-question (subagent-unresolved child)))))

(define (subagent-result? x) (and (pair? x) (eq? (car x) 'subagent-result)))
(define (subagent-result-field result key) (field (cdr result) key))
(define (subagent-result-id x) (subagent-result-field x 'id))
(define (subagent-result-status x) (subagent-result-field x 'status))
(define (subagent-result-answer x) (subagent-result-field x 'answer))
(define (subagent-result-unresolved-question x)
  (subagent-result-field x 'unresolved-question))

;; ---------------------------------------------------------------------------
;; The two providers the component mounts
;; ---------------------------------------------------------------------------

;; subagent.md §What each provider gives the child: `spawn` starts a fresh session and no
;; context; `fork` seeds from the parent's completed turns. Both start a child agent and run
;; the loop over it; the answer is what the loop concluded.

(define (completed-entries session)
  "The parent's completed turns: what a fork may seed. A tool call whose result has not
   arrived is left out — a session seeded with one cannot be replayed."
  (filter (lambda (e)
            (memq (entry-kind-of e) '(task reply tool-result conclusion note summary)))
          (session-entries session)))

(define (new-child-session seed)
  "A fresh session, or one seeded with SEED's completed turns."
  (let ((s (session-open (list 'id "subagent"))))
    (for-each (lambda (e) (session-append s e)) seed)
    s))

(define (spawn-provider agent-svc loop-svc)
  "A provider that starts a child agent in a fresh session and runs its task."
  (lambda (parent-session task tools)
    (child-run agent-svc loop-svc (new-child-session '()) task)))

(define (fork-provider agent-svc loop-svc)
  "A provider that seeds the child from the parent's completed turns."
  (lambda (parent-session task tools)
    (let ((seed (if parent-session (completed-entries parent-session) '())))
      (child-run agent-svc loop-svc (new-child-session seed) task))))

(define (child-run agent-svc loop-svc session task)
  "Create a child agent over SESSION, run TASK to its conclusion, and return the child,
   carrying the answer and the stop that ends it."
  (let* ((created ((service-ref agent-svc 'create)
                   (list 'session session)
                   (list 'config (list (list 'id 'subagent)))))
         (handle (and (pair? created) (eq? (car created) 'created) (cadr created))))
    (if (not handle)
        (list 'child (list 'value session)
              (list 'answer (list 'failed (if (pair? created) (cadr created) 'no-agent))))
        (let* ((entry (agent-handle-agent handle))
               (outcome ((service-ref loop-svc 'run) entry (list 'task task)))
               (answer (if (and (pair? outcome) (eq? (car outcome) 'concluded))
                           (cadr outcome)
                           (list 'failed (if (pair? outcome) (car outcome) outcome)))))
          (list 'child
                (list 'value session)
                (list 'answer answer)
                (list 'stop (lambda ()
                              (catch #t
                                (lambda () (agent-handle-reclaim handle))
                                (lambda (key . args) #f)))))))))

;; ---------------------------------------------------------------------------
;; The component
;; ---------------------------------------------------------------------------

(define (component-provides) '(eutopia-subagent))
(define (component-version) "0.2.0")

(define* (subagent-service #:optional registry)
  "What a consumer of this component may call. The service holds one registry: a consumer
   starts children on it through `start`, and a deployment registers providers on it."
  (let ((registry (or registry (make-subagent-registry))))
    (list 'service
          (cons 'registry registry)
          (cons 'make-registry make-subagent-registry)
          (cons 'register-provider! register-provider!)
          (cons 'register-answerer! register-answerer!)
          (cons 'start (lambda (provider task . kw)
                         (apply start-subagent! registry provider task kw)))
          (cons 'await subagent-await)
          (cons 'reclaim! reclaim!)
          (cons 'unload-session! unload-session!)
          (cons 'tools subagent-tools)
          (cons 'live? subagent-live?)
          (cons 'agent subagent-agent))))

(define (subagent-effect-body ctx config)
  "The component's effect body. The kernel calls it as `(body instance-ctx config)`.

   The registry is a child of this component's own effect: `register-revert!` puts the
   reclaim in the accumulator the kernel runs when the component unloads, so unloading the
   component — the effect cascade — ends every child it started. No caller has to remember
   a shutdown call."
  (let* ((identity (field config 'identity))
         (registry (if identity
                       (make-subagent-registry (list 'identity identity))
                       (make-subagent-registry))))
    (ctx-effect ctx
                (lambda ()
                  (register-revert! (lambda () (reclaim-all! registry))))
                "subagent-children")
    ;; The two providers are mounted when the instance can run an agent: it has an agent
    ;; registry, the loop, and the session service. A deployment without them has a registry
    ;; it can register its own providers on.
    (let ((agents (ctx-ref/unchecked ctx 'eutopia-agent #f))
          (loop (ctx-ref/unchecked ctx 'eutopia-agent-loop #f)))
      (when (and agents loop)
        (register-provider! registry 'spawn (spawn-provider agents loop))
        (register-provider! registry 'fork (fork-provider agents loop))))
    (ctx-provide ctx 'eutopia-subagent (subagent-service registry))))
