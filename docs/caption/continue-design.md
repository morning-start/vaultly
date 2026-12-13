# Caption: 继续完善 Bitwarden 对标设计（Vaultly）

- Task: 把 docs/design/01-03 补全到「可施工」：新增 04 能力审计、05 模型与端口、06 决策记录、07 封闭集，回填 02·03 的引用与自检缺口；同时建一个能校验文档内 file:line 与文档间引用的检查器。本轮不改产品代码。
- Criteria:
  - C1 `docs/design/04-能力审计.md` 存在，能力表每行带 `file:line` 或「0 命中」，且写明本会话命令输出的数字（测试数/分析结果/文件数）。
  - C2 `docs/design/05-模型与端口.md` 存在，覆盖 5 个新能力（草稿/导入/导出/自动填充/泄露体检），每项给出：模型与字段来源、端口与准入理由、不变式＋失败码。
  - C3 `docs/design/06-决策记录.md` 存在，D 表 ≥8 条，每条有「取代了谁」列。
  - C4 `docs/design/07-封闭集.md` 存在，错误码目录里的每个码都能在代码或 03 中找到出处。
  - C5 02/03 里新增文档的编号引用可解析，自检缺口逐条有归宿（05/07 或「明确不做」）。
  - C6 `node docs/caption/check_refs.mjs` exit 0；注入一条坏引用时 exit 1（守卫证明）。
- Gate: `node docs/caption/check_refs.mjs` → exit 0（0 条失效引用、0 条失效交叉引用）
- Flow: B（文档），不改 lib/。代码批 0/1 未获批准，本轮不碰。
- Approved: 用户 seq 1380「继续完善」；问询三选一超时无回答（本会话两次 ask 均超时），按默认项 1「补全设计到可施工」推进，并把「若要改代码需另行批准」写进条目。

## Plan

- [x] 1. 文档引用检查器 + 跑通 01-03 | gate: `node docs/caption/check_refs.mjs` 报 0 失效；注入坏引用后 exit 1（entry 1）
- [x] 2. 04-能力审计.md（五态表 + P0/P1 + 命令输出） | deps: 1 | gate: 检查器覆盖 04 且全绿（entry 2；顺带把 02 的「搜索」由半改判为断）
- [x] 3. 05-模型与端口.md（5 个新能力） | deps: 1 | gate: 检查器全绿 + 每项 4 小节齐全（entry 3；豁免逻辑补到编号引用）
- [x] 4. 06-决策记录.md（D 表 ≥8） | deps: 1 | gate: 检查器全绿 + 每条有取代列（entry 4：10 条定案 + 2 条待定）
- [x] 5. 07-封闭集.md（错误码目录） | deps: 1 | gate: 每个码都能 grep 到出处（entry 5：17 个码 + check_codes.mjs，含自测）
- [x] 6. 回填 02/03 引用与自检缺口 | deps: 2,3,4,5 | gate: 检查器全绿 + 04-07 引用数 ≥4（entry 6：10 处引用，豁免 18 条）
- [x] 7. 口径对齐（02/04 行数差 1、台账条目分隔） | deps: 2,6 | gate: 双检查器全绿 + 02 含「行数差异」说明（entry 7）

## 1. 文档引用检查器 + 跑通 01-03

- Saw: docs/design/01-03 共 117 条路径引用、5 条编号引用；首次跑检查器报 101 条「文件不存在」，原因两类：文档里大量用**裸文件名**（`add_entry_page.dart:52`，仓库里同名文件有 5 个）、以及被引用的**计划产物**（`tool/wiring_check.dart`、`draft_store.dart` 等 15 个）本来就不存在。
- Decided: 不靠「记得写全路径」来保证可解析，而是让检查器（a）裸名按仓库根同名优先、再按唯一 basename 搜索，（b）用一个显式豁免清单 `check_refs.allow` 区分「计划中/仓库外」与「写错了」——豁免项必须能在 03 批次表里找到归宿；同时把 01/03 里裸写的 `android/app/src/main/AndroidManifest.xml` 改成完整路径。
- Did: 新增 `docs/caption/check_refs.mjs`（117 条引用全量校验 + `--self-test` 注入坏引用）与 `docs/caption/check_refs.allow`（15 条，按批次分组注释）；`docs/design/01-目标与资源.md`、`03-修复方案.md` 的 manifest 引用改为完整路径。
- Evidence: `node docs/caption/check_refs.mjs` → 「扫描 4 份文档：路径引用 117 条（计划中/外部 15 条已豁免），编号引用 5 条 / OK: 0 条失效引用」，exit 0；`node docs/caption/check_refs.mjs --self-test` → 注入的 「lib/definitely/not/here.dart:12」 与 「09-不存在的文档.md」 被拦下，「SELF-TEST OK」，exit 0（坏引用时检查器 exit 1）。
- Outcome: done

## 2. 04-能力审计.md（五态表 + 分级 + 未验证清单）

- Saw: 检查器首跑报了 4 条：仓库外的 `capability-states` 参考、台账里被引用的自测坏样本、以及裸写的 `android/app/src/main/AndroidManifest.xml`；复核 02 时发现它把「搜索」判成「半」，但五态里「有入口、运行时语义不对」应判**断**（入口在 `vault_page.dart:284` 起，语义错在 `:44`–`:56`）。
- Decided: 外部参考与自测样本走豁免/改写，不进结论；02 的搜索态、S02 现状、P0-1 现状与计数行按审计口径统一——这是证据推翻原判、不是漂移，记在本条。
- Did: 新增 `docs/design/04-能力审计.md`（20 行能力表、F1–F6 发现、P0/P1/P2 去向、4 条未验证）；改 `02-角色与场景.md` 的搜索态与三处口径、重算 19 行能力卡（通 9 / 断 1 / 半 4 / 无 5）；豁免清单加外部参考目录。
- Evidence: `node docs/caption/check_refs.mjs` → 「扫描 5 份文档：路径引用 158 条（计划中/外部 18 条已豁免），编号引用 6 条 / OK: 0 条失效引用」，exit 0；04 §1 记录本会话命令输出：`flutter analyze` → No issues found（6.3s）、`flutter test` → +101 All tests passed、lib 71 个 dart 文件、test 12 个。
- Outcome: done

## 3. 05-模型与端口.md（草稿/导入/导出/自动填充/泄露体检）

- Saw: 05 引用了 06、07 两份还没写的文档，检查器报 2 条「编号引用不存在」；同时发现检查器的豁免清单只作用于「路径引用」，编号引用那条分支没走豁免——规则写了一半。
- Decided: 两份文档属于「计划中」，用显式豁免（并在 allow 里注明「创建后必须删行」）；同时把豁免逻辑补到编号引用分支，否则规则形同虚设。
- Did: 新增 `docs/design/05-模型与端口.md`（5 个能力：模型字段与来源、端口准入理由、不变式＋失败码、非目标；另有 §6 不抽清单 4 条、§7 封闭集约束）；改 `docs/caption/check_refs.mjs` 的编号引用分支；allow 增加 06/07 两条计划项。
- Evidence: `node docs/caption/check_refs.mjs` → 「扫描 6 份文档：路径引用 170 条（计划中/外部 20 条已豁免），编号引用 9 条 / OK: 0 条失效引用」；`--self-test` 仍为 SELF-TEST OK（坏引用 exit 1）。
- Outcome: done

## 4. 06-决策记录.md（D 表 12 行）

- Saw: 05 里已经隐含了 6 个互相独立的定案（草稿加密、导入范围、明文导出授权、自动填充协议、体检外发口径、门禁形态），但它们只在文档行文里出现，改主意时没有「取代了谁」的痕迹；另外「文件夹是否保留」一直是待确认，却没有编号。
- Decided: 把定案收敛成 D 表（D-001…D-010），待定项单列编号（D-011 文件夹、D-012 导入后是否自动同步），并加一张「文档 → D」对应表，便于别处引用时校验。
- Did: 新增 `docs/design/06-决策记录.md`（10 条定案 + 2 条待定 + 对应表）。
- Evidence: `node docs/caption/check_refs.mjs` → 「扫描 7 份文档：路径引用 175 条（计划中/外部 21 条已豁免），编号引用 13 条 / OK: 0 条失效引用」；D-009 引用的唯一既有错误码在 `webdav_client.dart:459`。
- Outcome: done


## 5. 07-封闭集.md（错误码目录 17 个）

- Saw: 05 定义了 16 个新失败码，但全仓此前只有 1 个错误码常量；没有目录时「名字先登记」无从执行，批 0 的交叉校验也没有可校验的对象。
- Decided: 建目录（既有 1 + 新登记 16 = 17），并写一个可跑的校验器：每个码必须在目录之外出现（代码或 05/03），重复登记也算失败——这样「只登记不使用」和「使用了没登记」两侧都能被抓住。
- Did: 新增 `docs/design/07-封闭集.md`（按能力分组 6 节 + 计数与校验）与 `docs/caption/check_codes.mjs`；把 05 §7 的「20 个」更正为「16 个（目录共 17 行）」。
- Evidence: `node docs/caption/check_codes.mjs` → 「登记 17 个码（去重 17）/ OK: 每个码都有本目录之外的出处」，exit 0；`--self-test` → 随机幽灵码与同文件重名同时被拦下，「SELF-TEST OK」，exit 0（首版自测曾假绿：幽灵码写在检查器自身源码里被当成「有出处」，已改为运行时随机串）。
- Outcome: done

## 6. 回填 02/03 引用、收紧豁免清单、跑完整门禁

- Saw: 04–07 建好后，01/02/03 里没有一处指向它们；同时 allow 里还留着 06/07 两条「计划中」豁免——文档已存在却仍在豁免，等于门禁被自己放松。03 §8 的自检行也还写着「不适用/部分」。
- Decided: 把「文档 → 文档」的引用补成显式索引（01 顶部索引、02 §2/§4 的决策与判据、03 顶部的 D 与 05/07 指向），并从 allow 里删掉 06/07；自检行按事实改为 ✅（并注明代码侧交叉校验仍待批 0）。
- Did: 改 `01-目标与资源.md`、02-角色与场景.md、03-修复方案.md`；`docs/caption/check_refs.allow` 删 2 行（棘轮 20→18 条豁免）。
- Evidence: `node docs/caption/check_refs.mjs` → 「扫描 8 份文档：路径引用 181 条（计划中/外部 19 条已豁免），编号引用 27 条 / OK: 0 条失效引用」；`node docs/caption/check_codes.mjs` → 「登记 17 个码（去重 17）/ OK」；01-03 里对 04–07 的引用共 10 处。
- Outcome: done

## 7. 口径对齐：02 与 04 的行数差 1、台账条目分隔

- Saw: 02 的能力卡 19 行（通 9），04 的能力表 20 行（通 10）——同一个能力集在两份文档里数字不同，读者会当成矛盾；台账里第 2 条 `Outcome` 与第 3 条标题之间没有空行，markdown 渲染会把标题吞进正文。
- Decided: 在 02 §4 用一句话说明「差的那 1 行是 04 的 #20 后台保护类能力」，不改任何结论；台账统一在每条条目前置空行。判定标准是「读者会不会误读」，不是「看起来整齐」。
- Did: 改 `02-角色与场景.md`（+1 行口径说明）、`docs/caption/continue-design.md`（条目分隔）；把 `flutter test` 顺带改动的 `pubspec.lock` 回退（不属于本轮）。
- Evidence: `node docs/caption/check_refs.mjs` → OK，0 条失效（181 条路径引用 / 28 条编号引用）；`node docs/caption/check_codes.mjs` → OK（17 个码）；`Select-String '行数差异' 02` 命中 1 次；台账 `## ` 标题计数 8（Plan + 6 条目 + 收尾）。
- Outcome: done

## 收尾：本轮结论

- 门禁：`node docs/caption/check_refs.mjs` → **OK: 0 条失效引用**（8 份文档、181 条路径引用、27 条编号引用）；`node docs/caption/check_codes.mjs` → **OK**（17 个错误码都有目录外出处）；两条门禁的 `--self-test` 均能把注入的坏样本判为 exit 1。
- 判据：C1 ✅ 04 存在（20 行能力表 + 命令输出）；C2 ✅ 05 覆盖 5 个新能力（模型/端口/不变式+失败码/非目标 + 不抽清单）；C3 ✅ 06 有 10 条定案 + 2 条待定，每条带「取代了谁」；C4 ✅ 07 登记 17 个码且校验器绿；C5 ✅ 02/03 已引用 04–07（10 处），自检缺口两行改为 ✅；C6 ✅ 引用门禁 0 失效 + 自测证明能红。
- 死路（可复用）：① 首版检查器把裸文件名当根相对路径 → 101 条假失败，改为「根同名优先 + 唯一 basename」；② 首版 check_codes 的幽灵码写在自身源码里，自测**假绿**——改为运行时随机串后才真正拦住；③ PowerShell 里 git 命令不能用 `&&`，且反引号是转义符，内联 node -e 会把正则吃掉——脚本一律落文件。
- 未验证（不当作结论）：文件夹是否保留（D-011 待定）；导入后是否自动同步（D-012 待定）；300 条规模性能、AutofillService 可行性、HIBP 可达性、真机扫码路径（04 §6 四条）。
- 计划结局：6 项全部 `[x]`，无 `[~]`、无 `[-]`；产品代码零改动（本轮只写 docs/ 与 docs/caption/ 工具）。下一轮若要开工，起点是 03 的批 0（需用户批准 Flow A）。