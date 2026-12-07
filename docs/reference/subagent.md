# Subagent

English | [中文](subagent.zh.md)

## Scope

This document fixes `eutopia-subagent`: the provider registry, what each provider makes a child
inherit, and how a child is reclaimed. It does not define an agent — that is
[Agent](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/agent.md) — and it does not
define the tool that offers delegation to a model, which is `eutopia-tool-subagent`'s contract in
the tools repository.

## A registry of providers

**A caller names a provider; the provider starts the child.**

```scheme
(subagent-start
  (parent parent-agent)
  (provider 'fork)          ; spawn | fork | acp
  (task "Read the migration and report what is missing")
  (tools '(read_file grep)))
;; =>
(subagent-handle
  (id ...)
  (agent ...)               ; the child, owned by the parent
  (reclaim))                ; the function that ends it
```

| Field | Meaning |
|:--|:--|
| `parent` | The agent whose scope owns the child |
| `provider` | Which implementation starts it |
| `task` | What the child is asked to do |
| `tools` | What the child may call |

**A provider is a value of `config`, not a component.** A provider registers under a name, and a
caller selects by that name. Two providers may be mounted at once; `spawn` and `fork` differ in
what the child inherits, not in the interface they implement.

## What each provider gives the child

| Provider | Session | Context | Cost |
|:--|:--|:--|:--|
| `spawn` | Fresh | None — the task is the whole of what it knows | Lowest |
| `fork` | Seeded from the parent's completed turns | Everything the parent finished before this call | A prefix copy |
| `acp` | Its own, possibly on another machine | None by default | A process and a connection |

**`fork` seeds from completed turns only.** A seed that included the parent's current turn would
carry an unbalanced tool call — a call whose result has not arrived — and a session cannot be
replayed from that.

**The difference between `spawn` and `fork` is the context the child starts with, and that is a
decision about the task.** A child that must know what the parent already established needs
`fork`; one that has a self-contained task does better with `spawn`, because a smaller context is
a smaller cost.

## Reclamation

**Unloading the parent reclaims its children, through the effect cascade.**

| Event | What happens |
|:--|:--|
| The child finishes | Its result is returned to the parent, and its resources are released |
| The parent is unloaded | Every child it started is reclaimed |
| A child is reclaimed directly | Its handle's `reclaim` ends it |

**Reclamation is the revert of the effect that created the child.** It is not a shutdown call the
parent must remember to make; a parent that forgot would leave a process running, and the
composition model exists to make that impossible.

**`acp` is the case this guarantee is tested by.** A child in another process is reclaimed by the
same cascade, which means the effect carries the handle that ends it.

## What a child is not

| Not a child | What it is |
|:--|:--|
| A job | `eutopia-jobs` — background work with no agent of its own |
| A goal | `eutopia-goal` — state inside one session |
| A team member's agent | `eutopia-team` is a set of agents under one coordinator; each is still started by a provider |

**A child is an agent with a parent.** That is the whole of the distinction, and it is what makes
reclamation an effect rather than a protocol.

**A child is a tool of the agent that creates it.** It inherits no identity: the parent chooses
what it may do, and the deployment's identity — name, role, persona — stays the parent's. What a
child may call is a subset of what its creator may call, so a delegation cannot widen capability.

**A child may not ask a question.** Asking is a conversation with a person, and a tool does not
hold one. A child that needs an answer it cannot derive returns the unresolved question in its
result, and the creator asks. What it may ask about is bounded by the same rule the creator obeys:
an approval request reaches the direct creator first, not the root of a tree.

**The direct creator answers first.** A child two levels down is approved by its own creator,
which knows what it was for; an agent higher up knows only that something was delegated.

## What this component guarantees

| Guarantee | Consequence |
|:--|:--|
| A provider is selected by name | Two providers can be mounted at once |
| `fork` seeds only completed turns | A seeded session replays cleanly |
| Context inheritance is a provider property | The choice is about the task, not the transport |
| Unloading a parent reclaims its children | No orphan survives its parent |
| Reclamation is the creating effect's revert | No shutdown call to forget |
