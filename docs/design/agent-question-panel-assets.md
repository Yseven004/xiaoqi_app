# Agent 提问卡片图形资产清单

| 状态 | 来源 | SVG | viewBox | 卡片显示尺寸 | 消费组件 |
|---|---|---|---|---|---|
| 单选未选中 | 本项目第一张提问卡片方向；按 24×24 控件网格重建 | `assets/images/agent_question_radio_unselected.svg` | `0 0 24 24` | 20×20 dp（64×64 预览） | `_AgentQuestionPanelSurface` |
| 单选已选中 | 同上，增加内圆选中标记 | `assets/images/agent_question_radio_selected.svg` | `0 0 24 24` | 20×20 dp（64×64 预览） | `_AgentQuestionPanelSurface` |
| 多选未选中 | 同上，圆角方框轮廓 | `assets/images/agent_question_checkbox_unselected.svg` | `0 0 24 24` | 20×20 dp（64×64 预览） | `_AgentQuestionPanelSurface` |
| 多选已选中 | 同上，深色填充与白色勾选 | `assets/images/agent_question_checkbox_selected.svg` | `0 0 24 24` | 20×20 dp（64×64 预览） | `_AgentQuestionPanelSurface` |
| 暂停任务 | 复用项目现有暂停图形 | `assets/icons/note_format/pause.svg` | `0 0 24 24` | 16×16 dp | `_AgentQuestionPanelSurface` |

预览：`docs/design/agent-question-panel-assets-preview.png`。所有图形使用黑、白、灰的项目简约样式；未使用截图裁片或内嵌位图。
