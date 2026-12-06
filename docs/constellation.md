# Constellation

English | [中文](#中文)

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
## 中文

### 星座

#### 范围

本文固定 `eutopia-constellation`：哪些实例存在、一个实例的角色被记录下来是为了什么、以及这个
登记表不做什么。它不定义一个实例——那在
[体系结构](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/architecture.zh.md)——
它也不判定谁被允许与谁通话，那是 `eutopia-access`。

#### 一个实例登记表

**一个实例以一个名字、一个地址、一个角色登记。**

```scheme
(constellation-register
  (name "buildcentre01")
  (endpoint (a2a "..." ))
  (role orchestrator))
```

| 字段 | 含义 |
|:--|:--|
| `name` | 另一个实例如何指称它 |
| `endpoint` | 它的协议面在哪里 |
| `role` | 它是做什么用的——`executor`、`orchestrator`、`guardian` |

**登记表正是让「向上游上报一个请求」可被寻址的东西。** 一个观察到值得改进的失败的实例，需要
知道哪个实例接收请求，而那个答案是一次查找，不是一个常量。

**这里的角色是一条记录，不是一份许可。** 它说一个实例是做什么用的；它是否可以做什么是一个
策略问题，属于别处。

#### 一个角色是为了什么

| 角色 | 它对实例意味着什么 |
|:--|:--|
| `executor` | 观察并上报；不改进 |
| `orchestrator` | 接收请求，可以改进 |
| `guardian` | 观察；可以持有否决 |

**角色被记录下来，是为了让一个实例能决定把请求送到哪里，也让一个读者能看见一个部署的形状。**
它们不在这里被强制执行。

**一个实例可以缺席，而登记表仍然持有它的行。** 一个已登记但不作应答的实例，是关于部署的一个
事实，在发出请求时被发现，而不是由登记表探测出来。

#### 登记表不做什么

| 不属于登记表 | 属于 |
|:--|:--|
| 判定谁可以调用谁 | `eutopia-access` |
| 投递一条消息 | `eutopia-protocol-a2a` |
| 判定一个实例是否可以改进 | 策略文件，按[改进](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/rsi.zh.md) |
| 对实例做健康检查 | 没有谁——一个失败的请求就是答案 |

**登记表持有行并回答查找。** 抵达一个端点、判断一个角色、以及决定一个请求，是三个不同组件的
工作。

#### 本组件保证什么

| 保证 | 后果 |
|:--|:--|
| 一个实例按名字寻址 | 调用者不硬编码一个端点 |
| 角色被记录，不被强制 | 策略留在策略文件里 |
| 缺席的实例保留它的行 | 当部署的一部分停摆时，它的形状仍然可见 |
| 登记表不投递任何东西 | 抵达端点是协议的工作 |