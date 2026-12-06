# Subagent

English | [中文](#中文)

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

## What this component guarantees

| Guarantee | Consequence |
|:--|:--|
| A provider is selected by name | Two providers can be mounted at once |
| `fork` seeds only completed turns | A seeded session replays cleanly |
| Context inheritance is a provider property | The choice is about the task, not the transport |
| Unloading a parent reclaims its children | No orphan survives its parent |
| Reclamation is the creating effect's revert | No shutdown call to forget |
## 中文

### 子智能体

#### 范围

本文固定 `eutopia-subagent`：提供者登记表、每个提供者让一个孩子继承什么、以及一个孩子如何被
回收。它不定义一个智能体——那在
[智能体](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/agent.zh.md)——它也不定义
向模型提供委托的那个工具，那属于工具仓里 `eutopia-tool-subagent` 的契约。

#### 一个提供者登记表

**调用者点名一个提供者；提供者启动那个孩子。**

```scheme
(subagent-start
  (parent parent-agent)
  (provider 'fork)          ; spawn | fork | acp
  (task "Read the migration and report what is missing")
  (tools '(read_file grep)))
;; =>
(subagent-handle
  (id ...)
  (agent ...)               ; 孩子，由父拥有
  (reclaim))                ; 结束它的函数
```

| 字段 | 含义 |
|:--|:--|
| `parent` | 作用域拥有这个孩子的那个智能体 |
| `provider` | 哪个实现来启动它 |
| `task` | 孩子被要求做什么 |
| `tools` | 孩子可以调用什么 |

**提供者是 `config` 的一个值，不是组件。** 提供者按一个名字登记，调用者按那个名字选择。两个
提供者可以同时被装载；`spawn` 与 `fork` 在「孩子继承什么」上不同，不在它们实现的接口上不同。

#### 每个提供者给孩子什么

| 提供者 | 会话 | 上下文 | 代价 |
|:--|:--|:--|:--|
| `spawn` | 全新 | 无——任务就是它所知道的全部 | 最低 |
| `fork` | 以父已完成的轮次播种 | 父在这次调用之前完成的一切 | 一份前缀拷贝 |
| `acp` | 它自己的，可能在另一台机器上 | 默认无 | 一个进程与一条连接 |

**`fork` 只用已完成的轮次播种。** 一个包含父当前轮次的种子会携带一次不平衡的工具调用——一次
结果尚未抵达的调用——而会话无法从那里重放。

**`spawn` 与 `fork` 的区别是孩子开始时带着的上下文，那是关于任务的一个决定。** 必须知道父已经
确立了什么的孩子需要 `fork`；任务自足的孩子用 `spawn` 更好，因为更小的上下文是更小的代价。

#### 回收

**卸载父会回收它的孩子，经由效应级联。**

| 事件 | 发生什么 |
|:--|:--|
| 孩子完成 | 它的结果返回父，它的资源被释放 |
| 父被卸载 | 它启动过的每一个孩子都被回收 |
| 一个孩子被直接回收 | 它的句柄上的 `reclaim` 结束它 |

**回收是「创建那个孩子的效应」的逆操作。** 它不是父必须记得去做的一次关闭调用；一个忘了的父
会留下一个运行中的进程，而组合模型的存在正是为了让它不可能。

**`acp` 是这个保证被检验的那一种。** 另一个进程里的孩子被同一条级联回收，这意味着那个效应
携带了结束它的句柄。

#### 一个孩子不是什么

| 不是孩子 | 它是什么 |
|:--|:--|
| 一个作业 | `eutopia-jobs`——没有自己智能体的后台工作 |
| 一个目标 | `eutopia-goal`——一个会话之内的状态 |
| 团队成员的智能体 | `eutopia-team` 是一个协调者之下的若干智能体；每一个仍由某个提供者启动 |

**一个孩子是一个有父的智能体。** 这就是那个区别的全部，也正是它让回收成为一个效应而不是一个
协议。

#### 本组件保证什么

| 保证 | 后果 |
|:--|:--|
| 提供者按名字选择 | 两个提供者可以同时被装载 |
| `fork` 只用已完成的轮次播种 | 被播种的会话干净地重放 |
| 上下文继承是提供者的性质 | 选择是关于任务的，不是关于传输的 |
| 卸载父会回收它的孩子 | 没有孤儿活过它的父 |
| 回收是创建效应的逆操作 | 没有要记得的关闭调用 |