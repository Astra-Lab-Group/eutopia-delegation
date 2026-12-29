;;; The delegation contract, as executable assertions.
;;;
;;; Every test here is written from a clause of the documents in docs/reference/. The
;;; implementation is expected to satisfy them; a failing test means the implementation
;;; departs from the contract, not that the test is wrong.
;;;
;;; The interface these assertions call is the one docs/reference/subagent.md fixes: a
;;; registry of providers, start-subagent!, the handle as the creating effect's revert, and
;;; unload-agent! as the cascade that reclaims a parent's children.
;;;
;;; Run: guix shell -D -f guix.scm -- make contract
;;; Exits non-zero if any assertion fails.

(use-modules (srfi srfi-1)
             (ice-9 format)
             (eutopia cordis)
             (eutopia service)
             (eutopia session)
             (eutopia history-projection)
             (eutopia subagent)
             (eutopia constellation))

;;; ---------------------------------------------------------------------------
;;; Harness
;;; ---------------------------------------------------------------------------

(define passed 0)
(define failed 0)

(define (check name thunk)
  (let ((result (catch #t thunk (lambda (key . args) (cons 'error (cons key args))))))
    (cond ((eq? result #t)
           (set! passed (+ passed 1))
           (format #t "ok   ~a~%" name))
          (else
           (set! failed (+ failed 1))
           (format #t "FAIL ~a~%" name)
           (unless (eq? result #f)
             (format #t "     ~a~%" result))))))

(define-syntax check-that
  (syntax-rules ()
    ((_ name expr) (check name (lambda () expr)))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

;; An agent is a list of fields: name, role, its session, and whether it has an identity of
;; its own. Nothing here builds one through eutopia-agent — the subagent component takes the
;; parent it is given and does not create agents.
(define (field alist key)
  (let ((p (and (list? alist) (assq key (filter pair? alist)))))
    (and p (cdr p))))

(define (fresh-session)
  (session-open (list 'id "parent")))

(define (session-append! s e) (session-append s e))

(define (test-reply n)
  (session-entry (list 'kind 'reply)
                 (list 'content (string-append "reply " (number->string n)))
                 (list 'producer 'model)))

(define (test-tool-call n)
  (session-entry (list 'kind 'tool-call)
                 (list 'content (list (cons 'id (number->string n))))
                 (list 'producer 'model)))

(define (reply-entry? e) (eq? (entry-kind-of e) 'reply))
(define (tool-call-entry? e) (eq? (entry-kind-of e) 'tool-call))

;; A provider is a procedure of three things: the parent, the task and the tool set. What it
;; returns is the child's value — here a session, because what a child starts with is the
;; only thing spawn and fork differ in.
(define (make-spawn-provider)
  (lambda (parent task tools)
    (session-open (list 'id "spawned"))))

(define (make-fork-provider)
  (lambda (parent task tools)
    ;; Completed turns only: a reply is complete; a tool call with no result is not.
    (let ((seed (session-open (list 'id "forked"))))
      (for-each (lambda (e)
                  (when (or (reply-entry? e)
                            (eq? (entry-kind-of e) 'tool-result)
                            (eq? (entry-kind-of e) 'conclusion))
                    (session-append! seed e)))
                (session-entries parent))
      seed)))

;;; ---------------------------------------------------------------------------
;;; Invariant 1 — A caller names a provider.
;;;
;;; subagent.md §The interface: "A registry holds providers; a caller names one, and that
;;; provider starts the child."
;;; ---------------------------------------------------------------------------

(check-that "a caller names a provider and the provider starts the child"
  (let* ((r (make-subagent-registry))
         (started '()))
    (register-provider! r 'spawn (lambda (parent task tools) (set! started 'spawn) 'child))
    (register-provider! r 'fork (lambda (parent task tools) (set! started 'fork) 'child))
    (start-subagent! r 'fork "task" #:tools '())
    (eq? started 'fork)))

;;; ---------------------------------------------------------------------------
;;; Invariant 2 — A provider that is not mounted says so.
;;;
;;; subagent.md §The interface: "returns the child, or reports why it produced none."
;;; ---------------------------------------------------------------------------

(check-that "a provider that is not mounted is reported, not guessed"
  (let* ((r (make-subagent-registry)))
    (eq? (catch 'subagent-no-provider
            (lambda () (start-subagent! r 'nobody "task" #:tools '()) #f)
            (lambda (key . args) #t))
         #t)))

;;; ---------------------------------------------------------------------------
;;; Invariant 3 — `fork` seeds completed turns only.
;;;
;;; subagent.md §What each provider gives the child: "A seed that included the parent's
;;; current turn would carry an unbalanced tool call — a call whose result has not arrived —
;;; and a session cannot be replayed from that."
;;; ---------------------------------------------------------------------------

(check-that "fork seeds completed turns only"
  (let* ((parent (fresh-session))
         (r (make-subagent-registry)))
    (register-provider! r 'fork (make-fork-provider))
    ;; The parent has one completed turn and one turn in progress.
    (session-append! parent (test-reply 0))
    (session-append! parent (test-tool-call 1))
    (let* ((child (start-subagent! r 'fork "task" #:session parent))
           (seed (subagent-value child)))
      (and (not (any tool-call-entry? (session-entries seed)))
           (any reply-entry? (session-entries seed))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 4 — Context inheritance is a provider property.
;;;
;;; subagent.md §What each provider gives the child: "The difference between `spawn` and
;;; `fork` is the context the child starts with."
;;; ---------------------------------------------------------------------------

(check-that "spawn and fork differ only in what the child starts with"
  (let* ((r (make-subagent-registry))
         (parent (fresh-session)))
    (register-provider! r 'spawn (make-spawn-provider))
    (register-provider! r 'fork (make-fork-provider))
    (session-append! parent (test-reply 0))
    (let* ((a (start-subagent! r 'spawn "task" #:session parent))
           (b (start-subagent! r 'fork "task" #:session parent)))
      (and (null? (session-entries (subagent-value a)))
           (not (null? (session-entries (subagent-value b))))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 5 — Unloading the parent reclaims its children.
;;;
;;; subagent.md §Reclamation: "Unloading the parent reclaims its children, through the
;;; effect cascade."
;;; ---------------------------------------------------------------------------

(check-that "unloading the parent reclaims its children"
  (let* ((r (make-subagent-registry))
         (parent (fresh-session)))
    (register-provider! r 'spawn (make-spawn-provider))
    (let ((children (list (start-subagent! r 'spawn "one" #:session parent)
                          (start-subagent! r 'spawn "two" #:session parent))))
      (unload-session! parent)
      (every (lambda (c) (not (subagent-live? c))) children))))

;;; ---------------------------------------------------------------------------
;;; Invariant 6 — Reclamation is the effect's revert.
;;;
;;; subagent.md §Reclamation: "It is not a shutdown call the parent must remember to make."
;;; ---------------------------------------------------------------------------

(check-that "reclaiming through the handle needs no separate shutdown"
  (let* ((r (make-subagent-registry)))
    (register-provider! r 'spawn (make-spawn-provider))
    (let ((child (start-subagent! r 'spawn "task")))
      ((subagent-handle child))
      (not (subagent-live? child)))))

;;; ---------------------------------------------------------------------------
;;; Invariant 7 — A child inherits no identity.
;;;
;;; subagent.md §A child is a tool: "It inherits no identity: the parent chooses what it may
;;; do, and the deployment's identity — name, role, persona — stays the parent's."
;;; ---------------------------------------------------------------------------

(check-that "a child carries the deployment's identity"
  (let* ((r (make-subagent-registry (list 'identity (list 'name "eunomia") (list 'role 'orchestrator)))))
    (register-provider! r 'spawn (make-spawn-provider))
    (let* ((child (start-subagent! r 'spawn "task"))
           (view (subagent-agent child)))
      (and (string=? (field view 'name) "eunomia")
           (eq? (field view 'role) 'orchestrator)
           (not (field view 'own-identity))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 8 — A child's tool set is a subset of its creator's.
;;;
;;; subagent.md §A child is a tool: "What a child may call is a subset of what its creator
;;; may call, so a delegation cannot widen capability."
;;; ---------------------------------------------------------------------------

(check-that "a child's tool set is a subset of its creator's, and never widens"
  (let* ((r (make-subagent-registry))
         (creator-set '(read_file grep write_file)))
    (register-provider! r 'spawn (make-spawn-provider))
    (let* ((child (start-subagent! r 'spawn "task"
                                   #:parent-tools creator-set
                                   #:tools '(read_file net)))
           (child-set (subagent-tools child)))
      (and (lset<= equal? child-set creator-set)
           (not (member 'net child-set))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 9 — A child may not ask a question.
;;;
;;; subagent.md §A child is a tool: "Asking is a conversation with a person, and a tool does
;;; not hold one."
;;; ---------------------------------------------------------------------------

(check-that "a child cannot be given the asking tool"
  (let* ((r (make-subagent-registry)))
    (register-provider! r 'spawn (make-spawn-provider))
    (let ((child (start-subagent! r 'spawn "task" #:tools '(read_file ask_user_question))))
      (not (memq 'ask_user_question (subagent-tools child))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 10 — The direct creator answers first.
;;;
;;; subagent.md §A child is a tool: "An approval request reaches the direct creator first,
;;; not the root of a tree."
;;; ---------------------------------------------------------------------------

(check-that "an approval request reaches the direct creator first"
  (let* ((r (make-subagent-registry))
         (root (fresh-session))
         (asked '()))
    (register-provider! r 'spawn (make-spawn-provider))
    (let* ((middle (start-subagent! r 'spawn "middle" #:session root))
           (leaf (start-subagent! r 'spawn "leaf" #:session (subagent-value middle))))
      (register-answerer! r (lambda (creator question) (set! asked creator) 'allowed))
      (request-approval! leaf "may I")
      ;; The leaf's direct creator — the session the middle child was given — is asked,
      ;; not the root session behind it.
      (eq? asked (subagent-value middle)))))

;;; ---------------------------------------------------------------------------
;;; Invariant 11 — An instance is registered with three things.
;;;
;;; constellation.md §A registry of instances: "An instance is registered with a name, an
;;; address, and a role."
;;; ---------------------------------------------------------------------------

(check-that "an instance registers a name, an endpoint and a role"
  (let* ((c (fresh-constellation))
         (row (constellation-register! c "buildcentre01"
                                       (a2a-endpoint "https://example.test/")
                                       'executor)))
    (and (string=? (registry-name row) "buildcentre01")
         (endpoint? (registry-endpoint row))
         (eq? (registry-role row) 'executor))))

;;; ---------------------------------------------------------------------------
;;; Invariant 12 — A role is recorded, not enforced.
;;; ---------------------------------------------------------------------------

(check-that "registering a role grants nothing"
  (let* ((c (fresh-constellation))
         (_ (constellation-register! c "one" (a2a-endpoint "https://a.test/") 'executor))
         (row (constellation-lookup c "one")))
    (not (registry-grants row))))

;;; ---------------------------------------------------------------------------
;;; Invariant 13 — An absent instance keeps its row.
;;; ---------------------------------------------------------------------------

(check-that "an unreachable instance keeps its row"
  (let* ((c (fresh-constellation))
         (_ (constellation-register! c "gone" (a2a-endpoint "https://gone.test/") 'guardian)))
    (constellation-forget-unreachable! c)
    (and (constellation-lookup c "gone") #t)))

;;; ---------------------------------------------------------------------------
;;; Invariant 14 — The registry delivers nothing.
;;; ---------------------------------------------------------------------------

(check-that "the registry sends no message"
  (let* ((c (fresh-constellation))
         (sent 0))
    (register-deliverer! c (lambda (endpoint message) (set! sent (+ sent 1))))
    (constellation-register! c "one" (a2a-endpoint "https://a.test/") 'executor)
    (constellation-lookup c "one")
    (= 0 sent)))

;;; ---------------------------------------------------------------------------
;;; Invariant 15 — Who may call whom is not the registry's.
;;; ---------------------------------------------------------------------------

(check-that "the registry answers a lookup without judging it"
  (let* ((c (fresh-constellation))
         (_ (constellation-register! c "one" (a2a-endpoint "https://a.test/") 'executor)))
    ;; A lookup succeeds regardless of whether the caller is permitted to reach it:
    ;; the row is a fact, the permission is somebody else's question.
    (and (registry? (constellation-lookup c "one"))
         (not (registry-permitted? (constellation-lookup c "one") 'anyone)))))

;;; ---------------------------------------------------------------------------
;;; Invariant 11 — A child that owns a resource carries its stop.
;;;
;;; subagent.md §Reclamation: "the effect carries the handle that ends it."
;;; ---------------------------------------------------------------------------

(check-that "a child's stop runs on reclaim, and only once"
  (let* ((r (make-subagent-registry))
         (stopped 0))
    (register-provider! r 'spawn
      (lambda (parent task tools)
        (list 'child (list 'value 'resource)
              (list 'stop (lambda () (set! stopped (+ stopped 1)))))))
    (let ((child (start-subagent! r 'spawn "task")))
      (reclaim! child)
      (reclaim! child)
      (and (= stopped 1)
           (not (subagent-live? child))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 12 — Unloading the component reclaims its children (the effect cascade).
;;;
;;; subagent.md §Reclamation: "Unloading the parent reclaims its children, through the
;;; effect cascade." delegation.md: "A subagent is an effect on its parent component. When
;;; the parent unloads, its accumulator is applied and the subagent is terminated."
;;; ---------------------------------------------------------------------------

(check-that "unloading the component reclaims every child it started"
  (let* ((ctx (root-context))
         (def (component 'eutopia-subagent '() subagent-effect-body))
         (unload (ctx-use ctx def '())))
    (let* ((svc (ctx-ref ctx 'eutopia-subagent))
           (registry (service-ref svc 'registry)))
      ((service-ref svc 'register-provider!) registry 'spawn (make-spawn-provider))
      (let ((child ((service-ref svc 'start) 'spawn "task" #:session (fresh-session))))
        (and (subagent-live? child)
             (begin (unload)
                    (not (subagent-live? child))))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 13 — A spawn child runs the loop and answers with its conclusion.
;;;
;;; subagent.md §What each provider gives the child: "spawn | Fresh | None — the task is the
;;; whole of what it knows."
;;; ---------------------------------------------------------------------------

(define (stub-agent-service box)
  "A stub that records, in BOX, the session each create was given; a box because a
   parameter set! is local to the closure and the caller would never see it."
  (list 'service
        (cons 'create (lambda (session-field config)
                        (vector-set! box 0 (cons (cadr session-field) (vector-ref box 0)))
                        (list 'created (vector 'handle (list 'agent (cons 'name "child")) #f))))))

(define (stub-loop-service answer)
  (list 'service
        (cons 'run (lambda (entry task-fields) (list 'concluded answer)))))

(check-that "a spawn child runs the loop and answers with its conclusion"
  (let* ((ctx (root-context))
         (created (vector '())))
    (ctx-provide ctx 'eutopia-agent (stub-agent-service created))
    (ctx-provide ctx 'eutopia-agent-loop (stub-loop-service "the answer"))
    (subagent-effect-body ctx '())
    (let* ((svc (ctx-ref ctx 'eutopia-subagent))
           (child ((service-ref svc 'start) 'spawn "task" #:session (fresh-session))))
      (and (= 1 (length (vector-ref created 0)))
           (equal? (subagent-result-answer (subagent-await child)) "the answer")
           (subagent-live? child)))))

;;; ---------------------------------------------------------------------------
;;; Invariant 14 — A fork child is seeded from completed turns only.
;;;
;;; subagent.md §What each provider gives the child: "A seed that included the parent's
;;; current turn would carry an unbalanced tool call."
;;; ---------------------------------------------------------------------------

(check-that "a fork child is seeded from the parent's completed turns"
  (let* ((ctx (root-context))
         (created (vector '()))
         (parent (fresh-session)))
    (session-append! parent (test-reply 0))
    (session-append! parent (test-tool-call 1))
    (ctx-provide ctx 'eutopia-agent (stub-agent-service created))
    (ctx-provide ctx 'eutopia-agent-loop (stub-loop-service "done"))
    (subagent-effect-body ctx '())
    (let* ((svc (ctx-ref ctx 'eutopia-subagent))
           (child ((service-ref svc 'start) 'fork "task" #:session parent))
           (seed (cadr (assq 'value (cdr (subagent-value child))))))
      (and (any reply-entry? (session-entries seed))
           (not (any tool-call-entry? (session-entries seed)))))))

;;; ---------------------------------------------------------------------------

;;; assembly.md §What a component is: component-provides, component-version and the effect
;;; body named after the component.
(check-that "eutopia-constellation exports the component contract"
  (let ((iface (resolve-interface '(eutopia constellation))))
    (and (module-variable iface 'component-provides)
         (module-variable iface 'component-version)
         (module-variable iface 'constellation-effect-body)
         (equal? ((variable-ref (module-variable iface 'component-provides))) '(eutopia-constellation))
         #t)))

;;; ---------------------------------------------------------------------------
;;; session.md §Entries a component owns: a child's state belongs to the component that runs
;;; it, and its session is the durable direct creator the record already names (subagent.md
;;; §The parent is a session). The state goes under the component's own namespace so the
;;; record keeps it and the projection passes it over.
;;; ---------------------------------------------------------------------------

(define (subagent-entries session kind)
  (filter (lambda (e) (eq? (entry-kind-of e) kind)) (session-entries session)))

(check-that "a started child records its state in its parent's session"
  (let* ((parent (fresh-session))
         (r (make-subagent-registry)))
    (register-provider! r 'fork (make-fork-provider))
    (start-subagent! r 'fork "task" #:session parent)
    (let ((live (subagent-entries parent 'plugin:subagents/live)))
      (and (pair? live)
           (not (visible-entry? (car live)))))))

(check-that "reclaiming a child records the reclaim in its parent's session"
  (let* ((parent (fresh-session))
         (r (make-subagent-registry)))
    (register-provider! r 'fork (make-fork-provider))
    (let ((child (start-subagent! r 'fork "task" #:session parent)))
      (reclaim! child)
      (let ((reclaimed (subagent-entries parent 'plugin:subagents/reclaimed)))
        (and (pair? reclaimed)
             (not (visible-entry? (car reclaimed))))))))

(format #t "~%~a passed, ~a failed~%" passed failed)
(exit (if (zero? failed) 0 1))
