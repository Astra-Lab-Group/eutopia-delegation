# eutopia-delegation

English | [中文](#中文)

Handing work to another agent, and knowing which instances exist to hand it to.

## What this repository is

Two components.

| Component | Responsibility |
|:--|:--|
| `eutopia-subagent` | Starts, controls and reclaims a subordinate agent; `provider` selects how |
| `eutopia-constellation` | A registry of instances and their roles |

**A provider is a value of `config`, not a component.**

| Provider | What the child inherits |
|:--|:--|
| `spawn` | Its own session, its own system prompt, no parent context |
| `fork` | A seed taken from the parent's completed turns |
| `acp` | Nothing — it runs in another process, and the parent holds a handle |

**The provider decides what a child starts with, not how it is started.** All three register
against one interface and are selected by name.

## Read in this order

| Document | States |
|:--|:--|
| [Subagent](docs/reference/subagent.md) | The registry, the three providers, and how a child is reclaimed |
| [Constellation](docs/reference/constellation.md) | Which instances exist, and what an instance's role is for |

## Ground

The design this repository implements is in
[Eutopia's architecture](https://github.com/Astra-Lab-Group/eutopia). The agent a subagent
creates belongs to [Agent](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/agent.md).

## Build and check

```
guix shell -D -f guix.scm -- make check
```

## Licence

AGPL-3.0-or-later. See [LICENSE](LICENSE).

## 中文

# eutopia-delegation（中文）

## 这个仓库是什么

两个组件。

| 组件 | 职责 |
|:--|:--|
| `eutopia-subagent` | 启动、控制并回收一个下级智能体；`provider` 选择如何启动 |
| `eutopia-constellation` | 一个实例及其角色的登记表 |

**提供者是 `config` 的一个值，不是组件。**

| 提供者 | 孩子继承什么 |
|:--|:--|
| `spawn` | 它自己的会话、自己的系统提示、没有父上下文 |
| `fork` | 一个取自父已完成轮次的种子 |
| `acp` | 什么都不继承——它在另一个进程里运行，父持有一个句柄 |

**提供者决定一个孩子带着什么开始，而不决定它如何被启动。** 三者登记在同一个接口上，按名字
选择。

## 按这个顺序读

| 文档 | 陈述什么 |
|:--|:--|
| [子智能体](docs/reference/subagent.md#中文) | 登记表、三种提供者、以及一个孩子如何被回收 |
| [星座](docs/reference/constellation.md#中文) | 哪些实例存在，以及一个实例的角色是用来做什么的 |

## 依据

本仓库实现的实现在 [Eutopia 的体系结构](https://github.com/Astra-Lab-Group/eutopia)中。一个
子智能体所创建的智能体属于
[智能体](https://github.com/Astra-Lab-Group/eutopia/blob/master/docs/agent.zh.md)。

## 构建与检查

```
guix shell -D -f guix.scm -- make check
```

## 许可证

AGPL-3.0-or-later，见 [LICENSE](LICENSE)。
