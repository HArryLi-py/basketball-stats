# Basketball Stats · 篮球比赛系统

把场边记分、比赛回看和联赛实时看板连起来的 Flutter 与 Node.js 项目。

**联赛看板已上线 · 移动端持续开发** · [在线体验](https://hfls.harryli.top/)

场边人员记录得分、犯规、暂停和节次，必要时可以更正此前的事件。裁判端向联赛服务提交快照，计分与晋级模块检查比赛状态，观众端只读取公开汇总。录像和语音模块提供辅助线索，最终记分由人确认。

## 从哪里开始

- [lib/match_ops.dart](lib/match_ops.dart) 管理比赛事件。
- [lib/shot_tracker.dart](lib/shot_tracker.dart) 跟踪投篮候选。
- [league/protocol.cjs](league/protocol.cjs) 检查赛况并筛选可公开字段。
- [league/season.cjs](league/season.cjs) 计算循环赛排名和淘汰赛晋级。

## 运行与验证

Node.js 24 环境下执行 `node --test league/test/http.test.cjs` 可使用模拟赛况验证权限、重新连接、比分更正和晋级，7 项已通过。移动端使用 Flutter，运行 `flutter pub get` 后可从 lib/main.dart 阅读应用。

## 当前边界

未附球队报名表、真实计分数据库、比赛录像、签名与检测模型。移动端打包需自行配置平台工具和检测模型。本次未做移动端硬件实测。
