---
name: find-skills
description: 用户在找技能、插件或 MCP 连接，或任务确实缺少对应能力时，查找适用候选并解释选择依据。
---
# Find Skills
确认当前任务缺少什么能力。已有能力足够时直接使用。已有连接待登录时指向原连接。
缺少能力时调用 search_capability_market，给出少量公开搜索词，并核对实际用途和限制。
没有适用市场条目且用户允许联网时，用 web_search 搜索公开 GitHub 仓库。
用户给了 GitHub 链接可直接 inspect_github_capability。其他 GitHub 候选也先检查实际包及固定版本。
只找候选时给出来源、能做的事、尚需条件和其他可行候选。请用户选定差异明显的候选。
如果原任务需要安装，交给 Skill Installer 或 MCP 连接工具进行准确确认。查询不会安装或连接。
