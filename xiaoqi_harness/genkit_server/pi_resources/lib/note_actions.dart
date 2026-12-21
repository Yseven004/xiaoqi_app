/// Single source for the device tool's advertised actions and its read-only
/// directory. Showing a description never grants permission to run it.
typedef NoteOperation = ({String name, String use});

const _records = <String, NoteOperation>{
  'search': (name: '查找笔记', use: '按标题或正文关键词列出候选笔记。标题相近时先核对目标。'),
  'notebooks': (name: '查看笔记本', use: '查找当前账号的笔记本，指定保存位置时使用。'),
  'read': (name: '读取笔记', use: '按选定的笔记读取正文、图表与版本，作为局部修改的依据。'),
  'check_topic': (name: '核对主题', use: '写入前检查相近主题，避免把几次复习记成重复笔记。'),
  'create': (name: '新建图文笔记', use: '用本次提供的内容创建可编辑笔记。选模板时按示范组织，未选时自由排版。'),
  'append': (name: '续写笔记', use: '把新内容补到指定位置，保留已有正文和批注。'),
  'replace': (name: '替换内容', use: '根据当前版本改写已有内容。覆盖原稿前由你确认。'),
  'rename': (name: '重命名', use: '修改已选笔记的标题，保留正文。'),
  'move': (name: '移动笔记', use: '把选定笔记移到另一个已有的笔记本。'),
  'merge': (name: '合并笔记', use: '选定相关笔记后整合内容，先核对来源和目标。'),
  'attach': (name: '插入资料', use: '插入已提供的图片、视频或本次生成的可视化，只使用当前有权访问的资料。'),
};
const _editor = <String, NoteOperation>{
  'format': (name: '文字和段落格式', use: '按原文选择文字，调整颜色、字体、重点标记、标题和列表。也能对齐表格单元格。'),
  'edit_figure': (name: '修改图解', use: '根据图解序号改图中内容，保留图解以外的段落。'),
  'edit_table': (name: '修改表格', use: '按表格序号更新行列内容。修改前先核对当前版本。'),
  'layout_media': (name: '调整图片与视频', use: '按媒体序号设置位置和裁剪范围，图片可调整宽度，视频保留插入尺寸。'),
};
const _draw = <String, NoteOperation>{
  'draw': (name: '绘图批注', use: '根据已定位的对象画圈、线、箭头或重点标记。需要启用画板，找不到对象时不会猜位置。'),
};
const _canvas = <String, NoteOperation>{
  'inspect_layout': (name: '查看排版和定位', use: '测量文字、单元格、图解和笔迹的位置。只有明确要求定位图片部位时，才提交对应图片进行识别。'),
  'edit_element': (name: '编辑页面元素', use: '调整便签、贴纸、公式、文本框、重点框和分隔线的位置、样式或间距，删除前需确认。'),
  'layout_figure': (name: '调整图解版式', use: '将图注移到图上方或下方，设置左对齐、居中或右对齐。'),
};
const _ink = <String, NoteOperation>{
  'edit_stroke': (name: '调整已有笔迹', use: '按笔迹编号移动、缩放、组合、调色或改变前后层次。需要启用画板，删除前需确认。'),
};

Map<String, NoteOperation> noteToolOperations({
  required bool editor,
  required bool canvas,
  required bool drawing,
}) => {
  ..._records,
  if (editor) ..._editor,
  if (editor && drawing) ..._draw,
  if (editor && canvas) ..._canvas,
  if (editor && canvas && drawing) ..._ink,
};
