;;; The delegation contract, as executable assertions.
;;;
;;; Every test here is written from a clause of the documents in docs/reference/. The
;;; implementation is expected to satisfy them; a failing test means the implementation
;;; departs from the contract, not that the test is wrong.
;;;
;;; The suite is written before the implementation exists, which is the point: it states
;;; what an implementation must do, in the terms the contract uses.
;;;
;;; Run: guix shell guile -- guile -L src test/invariants.scm
;;; Exits non-zero if any assertion fails.

(use-modules (srfi srfi-1)
             (ice-9 format))

;;; The modules under test. An implementation provides them.
(use-modules (eutopia subagent)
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
;;; Invariant 1 — A caller names a provider.
;;;
;;; subagent.md §A registry of providers: "A caller names a provider; the provider
;;; starts the child."
;;; ---------------------------------------------------------------------------

(check-that "a caller names a provider and the provider starts the child"
  (let* ((r (fresh-subagent-registry))
         (started '()))
    (register-provider! r 'spawn (lambda (parent task tools) (set! started 'spawn) 'child))
    (register-provider! r 'fork (lambda (parent task tools) (set! started 'fork) 'child))
    (start-subagent! r 'fork "task" #:tools '())
    (eq? started 'fork)))

;;; ---------------------------------------------------------------------------
;;; Invariant 2 — A provider is a config value.
;;;
;;; subagent.md §A registry of providers: "A provider is a value of `config`, not a
;;; component."
;;; ---------------------------------------------------------------------------

(check-that "a provider is a config value, not a component"
  (let* ((r (fresh-subagent-registry))
         (composition `((provider . spawn))))
    (and (symbol? (assq-ref composition 'provider))
         (not (component-row? (assq-ref composition 'provider))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 3 — `fork` seeds completed turns only.
;;;
;;; subagent.md §What each provider gives the child: "A seed that included the
;;; parent's current turn would carry an unbalanced tool call — a call whose result
;;; has not arrived — and a session cannot be replayed from that."
;;; ---------------------------------------------------------------------------

(check-that "fork seeds completed turns only"
  (let* ((parent (make-test-agent))
         (r (fresh-subagent-registry)))
    (register-provider! r 'fork make-fork-provider)
    ;; The parent has one completed turn and one turn in progress.
    (session-append! (agent-session parent) (test-reply 0))
    (session-append! (agent-session parent) (test-tool-call 1))
    (let* ((child (start-subagent! r 'fork "task" #:parent parent))
           (seed (agent-session child)))
      (and (not (any tool-call-entry? (session-entries seed)))
           (any reply-entry? (session-entries seed))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 4 — Context inheritance is a provider property.
;;;
;;; subagent.md §What each provider gives the child: "Context inheritance is a
;;; provider property."
;;; ---------------------------------------------------------------------------

(check-that "spawn and fork differ only in what the child starts with"
  (let* ((r (fresh-subagent-registry))
         (parent (make-test-agent)))
    (register-provider! r 'spawn make-spawn-provider)
    (register-provider! r 'fork make-fork-provider)
    (session-append! (agent-session parent) (test-reply 0))
    (let* ((a (start-subagent! r 'spawn "task" #:parent parent))
           (b (start-subagent! r 'fork "task" #:parent parent)))
      (and (null? (session-entries (agent-session a)))
           (not (null? (session-entries (agent-session b))))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 5 — Unloading the parent reclaims its children.
;;;
;;; subagent.md §Reclamation: "Unloading the parent reclaims its children, through
;;; the effect cascade."
;;; ---------------------------------------------------------------------------

(check-that "unloading the parent reclaims its children"
  (let* ((r (fresh-subagent-registry))
         (parent (make-test-agent))
         (children (list (start-subagent! r 'spawn "one" #:parent parent)
                         (start-subagent! r 'fork "two" #:parent parent))))
    (unload-agent! parent)
    (every (lambda (c) (not (subagent-live? c))) children)))

;;; ---------------------------------------------------------------------------
;;; Invariant 6 — Reclamation is the effect's revert.
;;;
;;; subagent.md §Reclamation: "It is not a shutdown call the parent must remember to
;;; make; a parent that forgot would leave a process running."
;;; ---------------------------------------------------------------------------

(check-that "reclaiming through the handle needs no separate shutdown"
  (let* ((r (fresh-subagent-registry))
         (shutdowns 0)
         (child (start-subagent! r 'spawn "task"
                                 #:on-shutdown (lambda () (set! shutdowns (+ shutdowns 1))))))
    (reclaim! child)
    (and (not (subagent-live? child))
         (= 0 shutdowns))))

;;; ---------------------------------------------------------------------------
;;; Invariant 7 — A child inherits no identity.
;;;
;;; subagent.md §A child is a tool: "It inherits no identity: the parent chooses what
;;; it may do, and the deployment's identity — name, role, persona — stays the
;;; parent's."
;;; ---------------------------------------------------------------------------

(check-that "a child carries the deployment's identity"
  (let* ((r (fresh-subagent-registry))
         (parent (make-test-agent #:name "eunomia" #:role 'orchestrator))
         (child (start-subagent! r 'spawn "task" #:parent parent)))
    (and (string=? (agent-name child) (agent-name parent))
         (eq? (agent-role child) (agent-role parent))
         (not (agent-has-identity-of-own? child)))))

;;; ---------------------------------------------------------------------------
;;; Invariant 8 — A child's tool set is a subset of its creator's.
;;;
;;; subagent.md §A child is a tool: "What a child may call is a subset of what its
;;; creator may call, so a delegation cannot widen capability."
;;; ---------------------------------------------------------------------------

(check-that "a child's tool set is a subset of its creator's"
  (let* ((r (fresh-subagent-registry))
         (creator-set '(read_file grep write_file)))
    (register-tool! 'read_file)
    (register-tool! 'grep)
    (register-tool! 'write_file)
    (register-tool! 'net)
    (let* ((child (start-subagent! r 'spawn "task" #:tools creator-set))
           (child-set (subagent-tools child)))
      (and (lset<= equal? child-set creator-set)
           (not (member 'net child-set))))))

;;; ---------------------------------------------------------------------------
;;; Invariant 9 — A child may not ask a question.
;;;
;;; subagent.md §A child is a tool: "Asking is a conversation with a person, and a
;;; tool does not hold one."
;;; ---------------------------------------------------------------------------

(check-that "a child cannot ask a question"
  (let* ((r (fresh-subagent-registry))
         (child (start-subagent! r 'spawn "task")))
    (not (tool-registered-in? (subagent-registry child) 'ask_user_question))))

;;; ---------------------------------------------------------------------------
;;; Invariant 10 — The direct creator answers first.
;;;
;;; subagent.md §A child is a tool: "An approval request reaches the direct creator
;;; first, not the root of a tree."
;;; ---------------------------------------------------------------------------

(check-that "an approval request reaches the direct creator first"
  (let* ((r (fresh-subagent-registry))
         (root (make-test-agent #:name "root"))
         (middle (start-subagent! r 'spawn "middle" #:parent root))
         (leaf (start-subagent! r 'spawn "leaf" #:parent middle))
         (asked '()))
    (register-answerer! r (lambda (agent) (set! asked (cons (agent-name agent) asked))))
    (request-approval! leaf "may I")
    ;; The leaf's creator — middle — is asked before root.
    (equal? asked (list (agent-name middle)))))

;;; ---------------------------------------------------------------------------
;;; Invariant 11 — An instance is registered with three things.
;;;
;;; constellation.md §A registry of instances: "An instance is registered with a
;;; name, an address, and a role."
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
;;;
;;; constellation.md §What a role is for: "They are not enforced here."
;;; ---------------------------------------------------------------------------

(check-that "registering a role grants nothing"
  (let* ((c (fresh-constellation))
         (_ (constellation-register! c "one" (a2a-endpoint "https://a.test/") 'executor))
         (row (constellation-lookup c "one")))
    (not (registry-grants row))))

;;; ---------------------------------------------------------------------------
;;; Invariant 13 — An absent instance keeps its row.
;;;
;;; constellation.md §What a role is for: "A registered instance that does not answer
;;; is a fact about the deployment, discovered when a request is sent rather than by
;;; the registry probing."
;;; ---------------------------------------------------------------------------

(check-that "an unreachable instance keeps its row"
  (let* ((c (fresh-constellation))
         (_ (constellation-register! c "gone" (a2a-endpoint "https://gone.test/") 'guardian)))
    (constellation-forget-unreachable! c)
    (and (constellation-lookup c "gone") #t)))

;;; ---------------------------------------------------------------------------
;;; Invariant 14 — The registry delivers nothing.
;;;
;;; constellation.md §What the registry does not do: "The registry holds rows and
;;; answers lookups."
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
;;;
;;; constellation.md §What the registry does not do: "Deciding who may call whom —
;;; `eutopia-access`."
;;; ---------------------------------------------------------------------------

(check-that "the registry answers a lookup without judging it"
  (let* ((c (fresh-constellation))
         (_ (constellation-register! c "one" (a2a-endpoint "https://a.test/") 'executor)))
    ;; A lookup succeeds regardless of whether the caller is permitted to reach it:
    ;; the row is a fact, the permission is somebody else's question.
    (and (registry? (constellation-lookup c "one"))
         (not (registry-permitted? (constellation-lookup c "one") 'anyone)))))

;;; ---------------------------------------------------------------------------

(format #t "~%~a passed, ~a failed~%" passed failed)
(exit (if (zero? failed) 0 1))
