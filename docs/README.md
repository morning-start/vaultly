# Vaultly 文档索引

> 单一事实源原则：架构决策看 ADR，现状摘要看本目录。各文档均在 front matter 标注版本与日期。

## 架构决策（ADR，单一事实源）

| 文档 | 内容 | 状态 |
|------|------|------|
| [03-架构与ADR.md](./03-架构与ADR.md) | ADR-001~005：行为基线先行、Service 瘦身、模型不可变化、同步语义标注、表单页拆分 | 已全部落地 |
| [08-多客户端架构与信任边界.md](./08-多客户端架构与信任边界.md) | ADR-006：DEK/KEK 密钥层次、原子写、墓碑/回收站、vaultly_core 抽包、浏览器扩展宿主方案 | R0-R4 已落地；R2b 及扩展宿主后续阶段待做 |

## 现状文档（2026-10-31 对照代码重写）

| 文档 | 内容 |
|------|------|
| [overview.md](./overview.md) | 项目概览、技术栈、路由、测试 |
| [architecture.md](./architecture.md) | 分层架构、模块依赖、密钥层次速览、存储与同步架构 |
| [security.md](./security.md) | 威胁模型、Argon2id/HKDF、DEK/KEK、存储加固、版本闸门 |
| [data-models.md](./data-models.md) | 不可变领域模型、墓碑、备份负载 v1/v2、序列化 |
| [modules.md](./modules.md) | 各模块入口/职责/边界清单 |

## 过程文档

| 文档 | 内容 | 状态 |
|------|------|------|
| [05-任务板.md](./05-任务板.md) | 架构专项任务跟踪与技术债登记 | 执行完毕（QA ACCEPT） |
| [06-风险与依赖.md](./06-风险与依赖.md) | 技术债与待办功能登记（D1-D5 / F1-F5） | 活跃维护 |
| [07-验收标准与用例.md](./07-验收标准与用例.md) | REVIEW 交接单（TL → QA） | 已归档 |
| [ui-redesign-proposal.md](./ui-redesign-proposal.md) | UI 重设计提案 | 已实施 P0-P2 |
| [tasks/ui-aesthetics/](./tasks/ui-aesthetics/README.md) | UI 美化分批实施记录 | 已实施 |

## 历史存档（仅供参考，不代表现状）

| 文档 | 说明 |
|------|------|
| [quality-report.md](./quality-report.md) | 2026-06 旧文档体系的质量自检报告，其统计对象（v2.4.1 版文档）已被本文档索引所列新文档取代 |
| [phases/README.md](./phases/README.md) | 2026-08 代码审查后的阶段规划；P1 安全项与 P3 质量项大部分经由 ADR-001~006 落地，以 ADR 文档为准 |

## 根目录

- [README.md](../README.md) — 项目介绍、下载、快速开始
- [CHANGELOG.md](../CHANGELOG.md) — 版本变更（含 4.0.1 与未发布的破坏性变更说明）
- [CICD.md](../CICD.md) — CI/CD 流程
