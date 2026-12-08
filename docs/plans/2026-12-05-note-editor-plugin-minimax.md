# π 笔记编辑器插件 · 给 Minimax 的前端对接说明

2026-12-05 · 本地后端已可联调。Minimax 负责 Flutter 页面、键盘与系统分享面板。运行接口与示例见下文。配套见[插件后端说明](2026-12-05-note-editor-plugin-backend.md)。

## 开工先对齐两个入口

1. **插件市场入口**。插件注册数据已经沿用 `notes`，在「我的 → 内置插件」展示「笔记编辑器」，包含「整理读书笔记」和「创建可视化」。保留详情页现有「打开笔记」，直接复用该条目。
2. **笔记列表入口**。在截图所示列表右下角放「＋」。主页笔记弹层和资料库列表复用 `NoteManagementPage → AddChatNoteSheet`。由列表传点击当刻的筛选，编辑器使用独立页面。回到列表保留原搜索词、筛选、滚动和展开状态；为最后一行和底部手势区留空间。
3. **打开已有笔记**。复用 `_openNote` 的重读和失效检查。普通文字笔记直接进同一编辑页，先读，点标题或正文后才获得输入焦点。不要把所有 `type == text` 直接分配给编辑器，伴读快照、待 OCR 页和已存在的照片/AI 类型按后端解析的路由处理。编辑结束沿用 `NoteEditorResult.saved / deleted / unchanged` 刷新列表一次。

## 按录屏实现正文和工具栏

对照素材是用户提供的 53 秒屏录「屏幕录制 2026-12-05 195126.mp4」和笔记列表截图。在该工作机上的原始[参考录屏](<C:/Users/20833/Videos/屏幕录制/屏幕录制 2026-12-05 195126.mp4>)。录屏正文中文字是样例，不用作新建笔记的默认内容。

| 录屏位置 | 画面中有的操作 | 触屏实现和验收 |
|---|---|---|
| 页面全程 | 白底、大标题，下方灰色归属；左上编辑工具胶囊，右上评论、历史、更多、分享。 | 用笔记标题和所属笔记本替换示例。1000 像素宽录屏的正文约从 x=87 到 905，仅作比例参照。横屏保留留白，手机窄屏可收拢次要按钮，保证文字放大后仍能访问。 |
| 00:02 | T 菜单有一至三级标题、无序列表、有序列表、任务清单。 | 应用于所选段落；支持键盘输入、选区菜单、中文输入法组合文本。格式切换后保留正确的选区和滚动位置。 |
| 00:04–00:15 | 在当前编辑位置插入图片块。下缘「生成／添加图片」，前者切到块内提示词输入，后者可上传或从资料空间选。 | 「上传图像」走系统文件/图片选择；「从资料空间中选择」在 π 里选资料库的图片。选中后交给插件导入。取消返回原块；生成成功在原位替换占位。 |
| 00:18–00:28 | 默认表格为 3×3，首行浅灰。选单元格、整行或整列，相应区域有蓝色选框。列菜单显示两侧插入、移动、列宽和删除。 | 点单元格进入编辑，点行列把手开菜单；靠边时菜单在屏内。行菜单在录屏中部分被裁，行的上下插入、移动与删除为对称适配建议。提交当前单元格及列宽后才保存或退出。 |
| 00:32–00:43 | 插入菜单含创建可视化、创建子页面、视频、音频、文件；向下还有引用、代码块、数学公式、插入表格、水平分隔线、添加页面链接。 | 插入在当前光标或所选块旁。子页面创建新笔记；页面链接选择已有笔记。新建与链接均可返回原编辑位置。每个菜单项均须保存、重开并展示其内容。 |
| 00:32–00:37 | 「创建可视化」在正文原位出现描述输入框。 | 选择时只展开输入，提交才运行 `notes` 插件的内置技能。结果在原块可操作、可重开。真实交互以 OpenAI Pages 为基准。 |
| 00:43–00:52 | 视频块显示「添加附件／链接」。 | 本机媒体交给附件导入；链接交给类型及协议校验。音频采用同样的来源区分，通用文件显示文件名及打开动作。 |
| 右上角 | 评论、历史、分享在录屏里可见，具体行为由用户另行确定。 | 评论是本地选段批注；历史可预览、确认恢复；分享当前 PDF。更多菜单、左上末尾图标、右下气泡的内部动作没有录到；有既有、适用的操作才映射，不放无效按钮。 |

宽屏可参考原有 `NoteEditorControls`、`NoteEditorTableEmbedBuilder`、`NoteEditorHistory` 的控件。旧工具栏缺少部分文字样式、评论和插入项，旧表格菜单仅有前后插入和删除，旧存储格式也缺少列宽。Minimax 接共享的编码/解码与回调，Codex 负责新旧块都能保存和重开。可视化不要复用旧的固定两类图表作为新生成结果。

## Flutter 与本机服务接口

Flutter 从 `lib/services/note_editor_backend.dart` 导入插件入口，另从 `lib/services/database_service.dart` 导入 `DatabaseService`。编辑会话持有已保存的 `note` 和 `baseRevision`。页面持有尚未提交的输入与光标。可直接参照 `test/note_editor_backend_test.dart` 的 SQLite 用例。

| 操作 | 本地接口及返回 |
|---|---|
| 打开 | 用 `canOpenNoteEditor(note)` 判断路由。调用 `NoteEditorSession.openEditor(noteId: id)`，新建时省略 id，可传 `notebookId` 或 `bookId`。恢复同一草稿可传原 `draftKey`。读取 `session.note.title`、`session.delta`、`attachments`。若 `readOnly` 为真，展示原 `note.content` 并保留富文本原件。 |
| 自动保存 | 为已提交输入分配递增的 `editSeq`，初值取 `session.ackSeq + 1`。短防抖后提交完整文档。回执为 `(note, ackSeq)`，权威 Delta 在 `receipt.note.contentDelta`。页面仍有更新时继续提交，保留用户的新输入。后台、离页及导出前先提交输入法和表格，再排空保存任务。 |
| 附件 | `session.importAttachment(file, name:, kind:, mimeType:)` 或 `session.importMaterial(id, kind:, mimeType:)` 返回暂存的 `NoteAttachment`。将 `attachmentBlock(a)` 插入 Delta。保存成功后，正文和附件登记在同一事务。用 `session.readAttachment(relativePath)` 读取本笔记文件。文件选择取消时跳过导入。 |
| 表格和媒体链接 | `NoteEditorTable.decode(noteEmbed(insert).value)` 兼容旧矩阵及新格式。行、列和宽度修改后用 `NoteEditorTable(rows, widths).toInsert()` 写回。媒体网址用 `mediaLinkBlock('audio' 或 'video', uri)`。未知嵌入按原操作保留。 |
| 子页与已有页面 | `session.insertPageLink(offset:, throughSeq:, title:)` 在同一事务创建子笔记和父引用，返回子笔记。传 `targetId` 可链接已有笔记。父文档在 `session.note`，可以从空白新草稿直接创建子页。 |
| 批注 | 先保存选区所在版本，调用 `db.addComment(noteId, baseRevision:, start:, end:, quote:, body:, blockId:)`。`start/end` 是全文 UTF-16 半开区间，嵌入长度 1。`blockId` 可用于已有稳定块身份。`listComments(noteId)` 返回含 `id, body, start, end, quote, detached` 的行。用 `updateComment(noteId,id,body)` 或 `removeComment(noteId,id)` 修改。`detached == 1` 时展示摘录、保留批注。 |
| 历史 | `db.queryNoteBodyVersions(id)` → `db.previewNoteBodyVersion(id, versionId)`，预览结果是只读 `Note`。用户确认后调用 `session.restoreVersion(versionId, throughSeq: seq)` 获取并展示恢复的正文。 |
| 可视化和生图 | 见下一节，使用 `NoteGenerationService.instance`。读取本机成品用 `session.readVisualization(relativePath)`。用 `openNoteVisualization(artifact)` 获得带隔离策略的控制器，页面通过 `PlatformWebViewWidget` 承载。缺少平台支持时使用 `previewSvg`、`summary`。 |
| PDF 分享 | 先 flush，调用 `exportNotePdf(noteId, revision: receipt.note.updatedAt)`。返回 `(file, name, mimeType)`。如已有本机可信容器截图，可按不可变成品相对路径传 `currentPreviews: {path: pngBytes}`。每份 PDF 使用独立临时目录，分享面板关闭后可清理。 |

```dart
final session = await NoteEditorSession.openEditor(noteId: existingId);
// editor.document.toDelta().toJson() 转为 List<Map<String, dynamic>>。
await session.saveDraft(editSeq: seq, title: title, delta: ops);
final receipt = await session.flush(throughSeq: seq);
if (receipt.note.id != null) {
  final pdf = await exportNotePdf(receipt.note.id!, revision: receipt.note.updatedAt);
  // 前端将 pdf.file 作为 application/pdf 交给系统分享。
}
```

**身份与写入顺序。** 页面复用同一个 session，保管 `draftKey`、最新编辑序号和屏幕草稿。加载既有笔记时先读。返回时确认最新序号已保存，调用 `session.close()` 清理未使用的暂存文件。若数据库提示另一编辑会话修改了正文，保留屏幕草稿让用户重新载入或另存。 另存调用 `session.saveAsCopy(title:, delta:)`，返回独立会话，正文引用的可读附件会复制到新笔记。

**一次完整返回。** 用户在旧笔记的表格输入第 4 格文字，紧接着点系统返回。页面先完成输入法组合和单元格提交，假设最后编辑序号是 18，等待 `flush(throughSeq:18)`。若收到序号 17 的回执仍继续等待；18 已落盘且无更新的输入才 pop。重复点返回只处理一次。若写盘失败，保留输入、留在原页显示「重试」。空白新建直接返回 `unchanged`；退出键盘和退出页面要按平台实际的返回事件分别处理。

## 「创建可视化」的接口例子

1. 为块分配稳定的字符串 `blockId` 和整数修订（初始可取 0）。插入 `generationBlock(blockId, revision, prompt: prompt)`。保存并取得笔记 ID。生图同样插入占位并传 `kind: 'image'`。
2. 调用 `NoteGenerationService.instance.startGeneration(id, blockId: blockId, blockRevision: revision, prompt: prompt, selection: selectedText)`，取得 `operationId`。有已知任务时优先查询该任务。只有用户显式选择的笔记选段作为生成材料发送。
3. 调用 `observeGeneration(noteId, operationId)`，完成后拿到数据库里的权威笔记。无待提交输入时用 `session.acceptDocument(note)` 更新会话。若用户仍在写，先通过原会话提交当前输入，保存层会合并已绑定的生成结果，再采用回执。再次生成时传当前块的修订、沿用已有成品引用，成功才替换。服务端已选技能、任务文件和内容校验均在插件内处理。
4. 恢复页面时调用 `operations(noteId)` 查本机任务。状态为 `running` 时可继续 observe；用户取消调用 `cancelGeneration(noteId,operationId)`。已删除／换版的块会使旧任务失效。断网提示重试查询，同一操作不会重复创建笔记或覆盖已有成品。

**错误处理约定。** 文件选择或系统分享的取消属于正常返回。磁盘满或拒绝访问显示本地保存/导入错误；版本不一致保留草稿并刷新；技能停用、无服务会话、网络失败分别给对应文案；已取消或已被替换的操作丢弃迟到回执。真实服务不可用时显示实际状态，不在前端伪造示例成品。用于开发的测试替身只放在明确的联调环境中。

## 焦点、无障碍与 PDF

已有笔记打开无光标；新建建议同样先显示编辑页，点输入区域即写。没有内容的输入框在软键盘收起时退出焦点，布局动画不能抢回。已有文本时单独收起键盘保留文本；点击按钮或空白退出当前焦点并在当次点击执行，点另一个输入框正确转移。应用路由/进入页面使用静态占位。生成、导出或保存时可以在具体操作内反馈。

触摸设备点击块/单元格露出操作入口；菜单不能只靠悬停。为格式、批注、行列把手和生成状态提供读屏名称，键盘可返回正文；弹窗关闭恢复到对应操作位置。长文、横竖屏、大字号、软键盘和系统手势区域都要能访问「＋」和二级菜单。

**PDF 默认规则。** 导出当前已保存的图文正文，跳过本地批注和历史。可视化导出静态预览及摘要。前端直接调用系统 PDF 分享面板；取消面板保留原笔记。

## 双方联调交付顺序

- **第一批**。Codex 提供本机接口、示例笔记和可预置失败的联调数据；Minimax 接市场详情、两种列表入口、输入、自动保存和退出。用实际数据库重开验证后再通过这一批。
- **第二批**。用同一篇笔记覆盖标题/清单、表格行列调整、媒体与文件、子页/链接、选段批注、历史恢复。验收恢复后的图片、列宽、链接和旧笔记来源，检查列表返回状态。
- **第三批**。接真实内置技能与生图服务，验证取消、离线成品、在生成时删除块、修改后迟到回执、不可用服务；打开实际 PDF 分享给测试接收应用，检查文件排版和取消返回。
- **验收记录**。本地自动化已覆盖数据写入、迁移、批注与版本恢复、成品绑定和 PDF。手机、平板的键盘、系统分享、原位 WebView 与录屏对照留待前端联调。

## 2026-12-06 本地整页联调记录

主页笔记弹层和资料库列表共用 `NoteManagementPage`。右下角「＋」传入当前筛选，普通文字笔记按 ID 打开 `NoteEditorPage`。本轮从共用列表起跑，在隔离 SQLite 中检查写入结果。六条整页测试保存在 `test/note_editor_page_integration_test.dart`。

| 路径 | 本地验证结果 |
|---|---|
| 新建、自动保存、返回、重开 | 标题和正文末字写入，列表刷新。重开含空可视化输入框的笔记时，输入框保持失焦。打开插入菜单后按系统返回，编辑页仍在。 |
| 本地批注、版本 | 批注保存正文选区和摘录。历史预览可返回版本列表，恢复后编辑页和数据库均显示恢复的标题。损坏的旧富文本显示原有纯文本，退出保留旧记录。 |
| 平板表格 | 从插入菜单建立 3×3 表格，在最后一格输入后立即点返回，内容写入数据库。 |
| PDF | 从手机宽度的「更多 → 分享」生成 PDF，测试接收端读到文件并核对 MIME 类型和分享锚点，模拟取消后编辑页保留。插件层另有覆盖图文、静态预览、摘要及排除批注的测试。 |
| 可视化 | 从页面提交生成时，无服务会话会提示并保留描述。用预置成品验证离线重开能从附件读取标题、静态预览和摘要。再次生成失败后保留原成品。 |

**待验收。** 手机上从页面提交到真实生成服务并接收成品、设备 WebView 交互、系统文件选择器、真实 PDF 接收应用，以及手机和平板中文输入法。宽屏对照录屏约 00:20 的画面，当前标题距离顶栏更近，整页视觉复刻仍待对照。账号与跨设备同步等账号系统建立后另行对接。联调保留在本地。
