/// Versioned built-in skill shipped with the server binary.
const bookSearchSkillName = 'online-book-search';
const bookSearchSkillVersion = '1.0.3';
const bookSearchSkill = r'''
---
name: online-book-search
description: 用户要找电子书或核对可获取的版本时，查找来源并判断作品、版次和文件入口。
---

# 网上找书

1. 普通图书问答直接回答。已有候选足以回答版本问题时复用候选。
2. 找电子书先用 find_book_material 查书名、用户给出的作者、译者、ISBN 或主题。
   用户明确要求的版次、语言、格式不能放宽。作者原名、译名或查到的
   ISBN 可以作为网页搜索词。找到来源后用来源引用核查同一作品。
3. 没有合格入口时，优先检查结果中的来源引用，用 inspect_book_source
   核查书名、版次和文件。出版页、PDF/EPUB 直链及出版方标明的 EPUB 压缩包都用该工具。
   直链缺少出版证据时，按书名和来源找该文件的出版页。没有相关来源时用
   web_search 找出版方、作者或开放书库，再核查结果。需要比较网页文字证据时用 web_fetch。
4. 根据实际失败决定下一步。访问被拒绝时换一个有依据的来源。解析失败时
   查出版方的其他发行页。参数被忽略时调整用法。重复查询没有新证据就停止。
5. 每轮只选一个业务动作，最多五轮。有效入口可立即返回。整本由用户点击
   下载并导入后核验。书目、试读、章节、替代版和已失败入口不能当指定整本。
   搜索回报的 downloadable 表示有获取入口。verified 表示已核验完整文件，importable 表示可导入，实际保存以用户的导入回执为准。
   遇到 confirmationReason 与 candidateToken 时说明候选版本差异，让读者在书卡上决定是否接受；不能代为确认。
6. edition 使用来源标明的版次，publicationYear 仅表示来源注明的出版年份。ISBN 和格式按用户条件检索。
   attemptsRemaining 是剩余检索数，businessActionsRemaining 是可执行的业务动作数。reused 表示复用旧结果，不能计入新检索。
   在预算内继续有依据的新检索，发现已满足的入口即可回复。回报缺失、失败、超时和未核实的事实时保留其状态。
''';
