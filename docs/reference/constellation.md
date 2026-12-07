# Constellation

English | [中文](constellation.zh.md)

## Scope

This document fixes `eutopia-constellation`: which instances exist, what an instance's role is
recorded for, and what the registry does not do. It does not define an instance — that is
[Architecture](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/architecture.md) — and
it does not decide who is allowed to talk to whom, which is
`eutopia-access`.

## A registry of instances

**An instance is registered with a name, an address, and a role.**

```scheme
(constellation-register
  (name "buildcentre01")
  (endpoint (a2a "..." ))
  (role orchestrator))
```

| Field | Meaning |
|:--|:--|
| `name` | How another instance refers to it |
| `endpoint` | Where its protocol surface is |
| `role` | What it is for — `executor`, `orchestrator`, `guardian` |

**The registry is what makes "report a request upstream" addressable.** An instance that observes
a failure worth improving needs to know which instance receives requests, and that answer is a
lookup rather than a constant.

**A role here is an entry, not a permission.** It says what an instance is for; whether it may do
something is a policy question that belongs elsewhere.

## What a role is for

| Role | What it means for the instance |
|:--|:--|
| `executor` | Observes and reports; does not improve |
| `orchestrator` | Receives requests and may improve |
| `guardian` | Watches; may hold a veto |

**The roles are recorded so that one instance can decide where to send a request, and so a reader
can see the shape of a deployment.** They are not enforced here.

**An instance may be absent and the registry still holds its row.** A registered instance that
does not answer is a fact about the deployment, discovered when a request is sent rather than by
the registry probing.

## What the registry does not do

| Not the registry's | Whose |
|:--|:--|
| Deciding who may call whom | `eutopia-access` |
| Delivering a message | `eutopia-protocol-a2a` |
| Deciding whether an instance may improve | The policy file, per [RSI](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/rsi.md) |
| Health-checking an instance | Nobody — a request that fails is the answer |

**The registry holds rows and answers lookups.** Reaching an endpoint, judging a role, and
deciding about a request are three different components' work.

## What this component guarantees

| Guarantee | Consequence |
|:--|:--|
| An instance is addressed by name | A caller does not hard-code an endpoint |
| A role is recorded, not enforced | Policy stays in the policy file |
| An absent instance keeps its row | A deployment's shape is visible when part of it is down |
| The registry delivers nothing | Reaching an endpoint is the protocol's work |
