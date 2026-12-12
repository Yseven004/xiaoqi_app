# 在对话里查看可视化并找回文件

2026-12-12 用户确认。学习空间用户在看到「沉浸伴读」图解后点不开，追问又被要求重发。目标是复用聊天图片查看器，让 π 能识别刚才的图，按需找到其他已授权文件。用户确认检查通过后提交、推送并部署服务端，不打客户端安装包。

## 交互和范围

- 静态预览与交互图的封面都可点，复用图库的缩放、移动、标注、点位评论、完成回填和保存。保留「打开交互版本」独立入口。用已校验的 SVG 按比例生成高清 PNG，原 JSON 不变，不执行 HTML。返回遵循原有草稿规则。
- 先找当前文件和当前分支最近的交付，再按需检索当前账号其他对话的可见分支、已上传附件和资料库。仅查目录时不上传正文。重名或版本不清时先澄清，引用按任务和文件 ID 绑定。修改在本轮另存，原版本保留。没有另建网盘或全局索引。
- 手机文件只在需要时由用户确认并通过系统选择，提示会上传所选文件供本轮读取。取消、切换账号或会话、删除、过期、断网时停止或返回原因。禁止遍历设备、绕过书籍授权和放宽写入权限。
- 兼容契约 54。新客户端声明可接收文件查询中断，旧客户端不接收，旧服务端忽略可选能力。无数据迁移。停用声明可回退至当前任务和服务端可核验的历史引用。部署失败按标准流程恢复。使用现有任务与工具事件观测，禁止把本地路径、令牌或原始追踪写入交付记录。

## 依据与能力映射

客户端、服务端锁文件与实际缓存均为 [Genkit Dart 1.0.2](https://pub.dev/packages/genkit/versions/1.0.2)（[源码](https://github.com/genkit-ai/genkit-dart)，Apache-2.0）。下列 SDK 路径相对该版 lib/src/ai。以安装版实现为准。

| 需求 | 官方 API 和源码 | 既有接入与决定 | 补充能力与状态归属 |
| --- | --- | --- | --- |
| 引用上一轮 | agents/agent.dart 的 Session 与 agents/session.dart 的 getArtifacts、addArtifacts | 保留 CloudSessionStore 与选中快照，用现有任务产物记录校验引用 | 会话产物按名称管理，不能唯一定位其他任务的同名版本。业务按租户、账号和任务 ID 校验，任务文件日志持有内容 |
| 跨对话只读检索 | defineTool、tool.dart 的 ToolResult.interrupt、ToolFnArg.resumed，agents/agent_core.dart 的 respond、restart、resumeStream | 扩展 list_task_files、read_task_text_file、read_task_material，沿用客户端中断恢复 | 只有设备知道删除和分支选择、资料库关联与系统选择结果。设备按需解析引用，服务端按现有资料权限读，Genkit 持有中断和历史。将来若统一受权目录可直接提供这些引用，可移除设备查询 |
| 取消、分支、继续 | agents/agent_core.dart 的 snapshotId 和 AgentChat | 保留原停止、恢复、重新生成与工具调用标识，不增加模型阶段 | 当前任务和会话 revision 失效时丢弃结果，不保存新的执行历史 |
| 图片预览 | Flutter Picture.toImage | 复用 ChatImageGallery、原图保存及注释提交 | 仅适配已解析的 SVG 到图库 PNG 输入，按需转换，限制尺寸并释放图形资源。图库原生支持矢量时可移除适配 |
| 按需看历史图片 | Genkit 1.0.2 的 Message、MediaPart 与 generate | 复用附件服务 imagePart 和已有 _inspectImage，只在 read_task_material 核实所选项为图片时调用 | 普通资料正文不含图像像素，无法描述画面。原有识图入口处理一张受限图片和当前问题，支持取消，不暴露图片地址、不增加普通聊天必经步骤。若资料服务返回可用的图片描述，可移除此处转接 |

直接使用已有 [flutter_svg 2.3.0](https://pub.dev/packages/flutter_svg/versions/2.3.0)（MIT）、[file_picker 13.1.0](https://pub.dev/packages/file_picker/versions/13.1.0)（MIT）。参考 [Photo View 0.15.0](https://github.com/bluefireteam/photo_view)（MIT）的多来源缩放，不引入新的图库。参考 [Android 文件选择](https://developer.android.com/training/data-storage/shared/documents-files)、[W3C 区域批注](https://www.w3.org/TR/annotation-model/)、[OpenAI 文件查找](https://developers.openai.com/api/docs/guides/tools-file-search)、[Anthropic 工具设计](https://www.anthropic.com/engineering/writing-tools-for-agents)和 [ChatGPT 文件复用](https://help.openai.com/en/articles/20001052-using-library-to-manage-files-in-chatgpt)。仅借鉴筛选、分批返回、有限授权和按需读取。

验收分开记录。覆盖静态图点击及返回、交互入口、图像比例和尺寸、批注发送、历史版本、不同账号、删除和分支、取消及权限、兼容、工具追踪与发布健康。真机相册、文件选择、实际手势和真实账号另验。

## 实现与验收记录

- 服务端从当前分支最近 40 个任务中取最多 20 个公开交付，按逻辑路径取任务内最新版本。模型初始只收到前 4 个条目，调用原文件工具可查看其余。历史读取校验完整标识、实际路径、归属、体积与校验和。无账号的旧任务限制在原设备。插件和脚本的文件可见范围不扩大。
- 新客户端通过可选的 visual_preview 和 device_file_lookup 报告能力。普通对话的设备查询沿用已登录账号的权限和中断恢复。目录每页 12 项，跨会话重读前后检查所选分支和关联。手机文件在确认和系统选择后才列出，读取时沿用现有格式与 50 MB 限制。相同选择的后续分页复用本轮附件。继续沿用原资料、附件和会话保留规则。
- 通过本地 Genkit Developer UI 的合成账号运行真实模型，生成「沉浸伴读」静态图后在同一快照分支追问「我怎么无法点击查看」。早期结果曾把缺少正文图片链接当成未渲染，另存了副本。向模型提供客户端实际能力和入口后，两次新版请求均只查询目录并指向图解画面，未创建文件。未上报预览能力的请求询问实际点击现象。另一次读取先因省略任务编号被拒绝，随后用完整引用读回标题和 320 × 180 尺寸。未放宽同名文件的校验。这是模型抽样结果，不保证每次措辞一致。
- Flutter 的 9 组回归共 66 项通过，另有本地 390 × 844 组件对照 1 项通过。合成图解与同内容普通图片均等到原图解码后截图，PNG 校验和一致。模拟相册权限拒绝和重试，验证文件名及原始字节。改动范围静态检查无错误或警告，保留原有 44 条提示。没有运行中的 Flutter 调试进程。
- 在上一个服务端提交 5b5b71b 的隔离副本加入新版请求标记，使用原契约 54 跑通 3 项快照分支、取消恢复及权限中断回归。候选服务端用旧请求格式和新格式分别验证。未运行已分发 APK，未验证实体手机的文件授权、手势和相册写入。
- 服务端全包静态分析无问题。7 组 122 项回归通过，包含相同会话的目录 respond、读取 restart、指定版本、账号隔离、插件委派、停止恢复和分支。Windows 下先前有一个插件场景启动超时，用项目 CI 的预编译测试程序完整重跑通过。跨对话读取测试使用模拟模型和客户端回执，通过真实 HTTP 和 Genkit Agent 执行。
- 发布目标为 2026-12-12-visual-file-reuse，契约 54。先在本地和 GitHub 检查，再用仓库部署脚本验证目标提交、备份、激活、健康、数据和清理。发布结果以该提交的工作流和远端发布日志为准。
