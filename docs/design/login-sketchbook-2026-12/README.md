# π 登录页 · 坐标纸上的云朵朋友

设计提案 03 · 2026.12 · **手机与平板竖屏方案 04、单色斜光底色、平板收小按钮与横屏构图均已接入（2026-12-23）；手机按钮保持现状**

这一版按最新反馈调整：π 不再是像素风，改成**扁平手绘的奶油白云朵**，放在**坐标系 / 美术线性设计稿**里；首页主按钮恢复「输入邀请码」，邮箱登录回到按钮下方的圆形小图标；π 和铅笔橡皮一起下移；所有工具都留在屏幕内，不再出血。

## 先看这些

| 文件 | 内容 |
| --- | --- |
| [00-design-board.png](export/00-design-board.png) | 总览板：登录 + 邀请码 + 邮箱验证 + 角色设定 + 线稿设计 |
| [01-login-home.png](export/01-login-home.png) | 登录首页，390 × 844 @2x |
| [02-invite-beta.png](export/02-invite-beta.png) | 开通内测 · 输入邀请码 |
| [03-email-login.png](export/03-email-login.png) | 用邮箱登录 · 输入邮箱 |
| [04-email-code.png](export/04-email-code.png) | 用邮箱登录 · 输入验证码 |
| [05-pi-character.png](export/05-pi-character.png) | π 角色设定稿：手绘云朵、坐标纸、表情、色卡、造型参数 |
| [06-pi-line-study.png](export/06-pi-line-study.png) | π 线稿设计表：Front / Back / Eyes / Outline |
| [07-tablet-fullscreen.png](export/07-tablet-fullscreen.png) | **平板整屏方案 04**：与手机同布局的整屏插画，800 × 1280 @2x；已接入 |
| [08-color-palette-board.png](export/08-color-palette-board.png) | **底色与按钮探索（第一轮，保留记录）**：奶油日光 / 蜜桃手账 / 彩虹光晕；最终采用单色斜光 |
| [09-glow-directions-board.png](export/09-glow-directions-board.png) | **走光方向研究（上一轮）**：斜光 / 日晕 / 旋光，手机 + 平板竖屏 |
| [10-glow-landscape-board.png](export/10-glow-landscape-board.png) | **平板横屏 · 手绘斜光（已接入）**：保留竖屏上下次序，只按横屏调比例；A1 五道 / A2 九道 / A3 单色；不分栏 |
| [11-crayon-beam-board.png](export/11-crayon-beam-board.png) | **手机 + 平板竖屏 · 手绘斜光**：A1 五道 / A2 九道 / A3 单色；最终采用 A3 单色，平板按钮收小与横屏构图已接入；手机按钮保持现状 |

页面源文件是 [mockups.html](mockups.html)（`?screen=login|invite|email|code|character|line`）和 [board.html](board.html)，渲染截图在 [screens](screens)。

## 这一版改了什么

- **π 的形象**：改成扁平手绘的云朵——奶油白填色、黑描边、两颗豆豆眼、没有嘴；用平滑的手绘曲线代替像素阶梯，去掉像素网格和立体光影。轮廓以应用现有云朵角色为参考重新勾线，不直接使用像素图。
- **坐标系设计稿**：登录首屏、角色设定图和线稿设计表共用一套坐标纸语言——坐标轴、刻度、尺寸线、原点与手写标注；登录首屏也补上了「手绘描边」「豆豆眼」的虚线定位。尺寸为 200 × 165，眼睛 12 × 27、间距 50，手绘描边约 4.4。线稿表拆出 BACK、EYES、OUTLINE，不再有「像素描边 / STEP」。
- **登录首页**：黑色胶囊主按钮改回「输入邀请码」；「用邮箱登录」回到按钮下方，做成奶油黄圆形信封图标加文字标签；移除首页大字口号、邀请码之外的额外入口、「内测说明」和原先的邮箱说明行。协议行保留。
- **位置**：π 与坐标系整体下移，靠近画面中部；铅笔、橡皮紧接在坐标纸下方，不再悬空；工具仍保持倾斜、重叠、成堆的随手摆放，但**全部在屏幕内**。
- **弹窗**：补回「开通内测」的草稿纸便签弹窗；邮箱登录两张便签保留，插画换成手绘 π。验证码仍为 6 格输入。
- **静帧**：这版只有设计图，没有动画。

## 平板整屏方案 04（2026-12-23，已确认并接入；按钮尺寸与底色按单色斜光版更新）

用户反馈平板左右分栏与手机布局不一致。方案 04 回到**手机端同一结构**：整屏插画、底部居中操作区，不再分栏；同时按平板画幅重新排布和放大，而不是把手机稿居中留白。

- 画板 `800 × 1280`（3:2，对应用户平板 1080 × 1728 的纵横比比例）。插画主体按约 `1.7×` 放大：标题、坐标纸和 π 占满中部，工具从手机稿的两侧向纸张四周展开；所有工具仍在屏幕内，没有裁切。
- 底部次序与手机完全一致：黑色胶囊「输入邀请码」→ 奶油黄圆形信封入口 → 协议行。最终单色斜光版在 800 × 1280 画板上操作区宽 `448 dp`，主按钮 `448 × 60 dp`、19.5 sp，邮箱图标 `52 dp`、标签 13.5 sp，协议文字 13.5 sp；整组控件随画板在 `0.75–1.35×` 内缩放。协议链接保持加粗深色、无下划线；协议错误提示的固定预留位与手机端规则相同。方案 04 初次确认时的 540 × 72 等尺寸已由这组数值替代。
- 顶部为系统状态栏安全留白，底部为手势区留白；最终底色为单色斜光手绘纸底，不新增字体现。控件用系统字体（设计图中以 Noto 近似），插画标题与标注仍来自插画本身。
- 源文件：[tablet-login.html](tablet-login.html)，生成脚本 `make_tablet_mockup.py`，2x 渲染 [screens/tablet-proposal-04.png](screens/tablet-proposal-04.png)，与用户平板同尺寸预览 [screens/tablet-proposal-04-1080.png](screens/tablet-proposal-04-1080.png)，导出 [export/07-tablet-fullscreen.png](export/07-tablet-fullscreen.png)。初始纸面源渲染 [screens/@tablet-world.png](screens/@tablet-world.png) 保留作画板来源；应用内当前插画素材为单色斜光版，见 `assets/login/pi_login_tablet_world.webp` 与 `screens/@beam-tablet-art.png`。

**状态：已确认并接入应用（2026-12-23）。** 平板端点现在使用整屏插画、底部操作区与和手机一致的协议规则；原先的左右分栏实现与相关测试期望已替换。

## 底色与按钮探索（2026-12-23，第一轮；最终采用单色斜光）

用户要求：输入邀请码和用邮箱登录的按钮再收小一些；尝试黄色、粉色、多彩光晕三种底色，保持手绘风格；先不改应用代码。

- **三版底色**
  - A **奶油日光 / SUNLIT BUTTER**：黄油纸底，手绘日光射线和细排线；暖、亮，最接近现有坐标纸和手账纸张。
  - B **蜜桃手账 / PEACH BLUSH**：蜜桃粉晕染，彩铅弧线和细排线；更柔和、亲近。
  - C **彩虹光晕 / CRAYON GLOW**：奶油纸上叠奶油黄、蜜桃粉、薄荷、雾蓝、淡紫和蜜桃色光晕，加入多色彩铅射线、弧线与星点；最活泼，背景也最丰富。
- **按钮收小方案**：手机主按钮 `264 × 46`、字号 15.5 sp，邮箱图标 `40 dp`、标签 11.5 sp；平板主按钮 `448 × 60`、字号 19.5 sp，邮箱图标 `52 dp`、标签 13.5 sp。正式实现时保留至少 48 dp 的点击区；协议行字号不变。
- **手绘做法**：把插画导出为透明底手绘 PNG，叠在程序生成的手绘纸底上；纸底包含水彩/色粉式晕染、彩铅射线和弧线、斜线排线、散落星点与纸纹。按钮、协议行仍用系统字体。这个方向与当前“整张不透明 WebP 插画”的实现不同，接入时需要新增透明插画和底色层（或为每套底色烘焙整屏资源）。
- **手机与平板**：同一套底色同时出手机 `390 × 844` 和平板 `800 × 1280` 两版；平板按钮也随本次方案收小。标题、坐标纸、π 和全部工具保持同一手绘构图。
- **文件**：汇总板 [08-color-palette-board.png](export/08-color-palette-board.png)；单张渲染在 `screens/palette-phone-*.png` 与 `screens/palette-tablet-*.png`；透明插画源渲染为 `screens/@phone-art-transparent.png`、`screens/@tablet-art-transparent.png`。生成脚本为 `make_transparent_art.py`、`make_palette_mockups.py`、`make_palette_board.py`，页面源为 `phone-art-transparent.html`、`tablet-art-transparent.html`、`palette-phone.html`、`palette-tablet.html`。
- **状态：第一轮设计提案，保留作探索记录。** 后续用户选择斜光并迭代为单色斜光；按钮最终按“手机不动、平板收小”接入，见下文与 `DESIGN.md`。

## 手绘斜光与平板横屏（2026-12-23，已确认并接入）

用户先确认彩虹光晕并选择**斜光**，随后要求：斜光要有间隔、尽量覆盖整个画面，并增强手绘插画感；横屏不要分栏，保留竖屏的上下构图和工具相对位置，只按横屏调比例。最终选择 **A3 单色斜光**并开始实现。

- **走光方向（上一轮）**：A 斜光 / B 日晕 / C 旋光仍保存在 [09-glow-directions-board.png](export/09-glow-directions-board.png) 和对应竖屏单张；本轮采用其中的斜光并继续迭代。
- **手绘斜光 A1 / A2 / A3**：
  - A1 **五道斜光**：五道宽虹光带，带与带之间留出明显的纸色间隔；彩铅排线、短笔触、纸纹和星点让光带成为手绘笔触，铺到四角。
  - A2 **九道斜光**：九道更细的虹光带，间隔更密，整屏覆盖更均匀。
  - A3 **单色斜光**（最终采用）：每道只取一种粉彩，整体仍是彩虹；比多色版更安静，手绘纹理更清楚。
  - 三版都避免“只在中间一条光带”：光带在画面四角仍有分布，只是间隔疏密不同。
- **横屏布局（已接入）**：`1280 × 800`（16:10，对应 1728 × 1080）。保留竖屏的上下次序和工具相对位置：标题在上，坐标纸与 π 在中间，铅笔橡皮在下方，书堆和烧瓶仍在底部角落；只拉宽画布、调整间距与大小。顶部工具让开状态栏；操作区仍居中置底，不分栏、不裁切工具，也不把竖屏插画居中留白。横屏控件间距略收紧（主按钮与邮箱 16 dp、邮箱与协议 40 dp），按钮尺寸不变。
- **最终接入范围**：单色斜光底色与插画烘焙成三套整屏 WebP，分别用于手机、平板竖屏、平板横屏；平板竖屏按钮按 A3 方案收小与重新定位。按用户最终补充，**手机按钮尺寸与位置保持不变**，所以板 10/11 手机栏里演示的收小按钮没有接入手机；手机仍为 52 dp / 17 sp 主按钮、48 dp 邮箱入口与 320 dp 操作区宽度。
- **文件**：
  - 汇总板：[10-glow-landscape-board.png](export/10-glow-landscape-board.png)（横屏，A1/A2/A3；已接入横屏构图）、[11-crayon-beam-board.png](export/11-crayon-beam-board.png)（手机 + 平板竖屏，A1/A2/A3；最终采用 A3，平板按钮已接入、手机保持现状）；[09-glow-directions-board.png](export/09-glow-directions-board.png) 为上一轮走光方向。
  - 单张：`screens/glow-phone-{beam5,beam9,beamsingle}.png`、`screens/glow-tablet-{beam5,beam9,beamsingle}.png`、`screens/glow-landscape-{beam5,beam9,beamsingle}.png`；上一轮 B/C 的竖屏单张保留。
  - 应用资产：`assets/login/pi_login_world.webp`、`pi_login_tablet_world.webp`、`pi_login_landscape_world.webp` 由 `@beam-phone-art.png`、`@beam-tablet-art.png`、`@beam-landscape-art.png` 生成；详见“应用资产与来源”。
  - 源：透明插画 `screens/@phone-art-transparent.png`、`screens/@tablet-art-transparent.png`、`screens/@landscape-art-transparent.png`；横屏插画 `landscape-art-transparent.html` 由 `make_landscape_art.py` 按竖屏上下次序重排。页面 `glow-phone.html`、`glow-tablet.html`、`glow-landscape.html`；生成脚本 `make_glow_variants.py`、`make_beam_board.py`；板 09 生成脚本 `make_glow_board.py`。
- **状态：已接入应用（2026-12-23）。** 手机按钮按最终反馈保持现状；平板竖屏和横屏按钮/布局按本方案接入。

## 保留与取舍

- 登录方式：邀请码是主入口，邮箱登录在下方作为次入口；内测说明移除。
- 沿用现有文案：「使用收到的一次性邀请码，开通 π 账号」「用已绑定的邮箱验证身份，登录原来的 π 账号」「如果该邮箱已绑定 π 账号，验证码会发送到邮箱」「重新发送 39s」「登录原账号」。
- 示例邮箱 `hello@example.com`、验证码 `240816` 为占位，不使用真实账号信息。
- 协议行已接入：必须勾选才能登录；协议正文与链接待补，当前以轻提示占位。
- `screens/` 是设计渲染截图，`export/` 是命名后的交付图片。

## 实现决定（2026-12-23）

1. 协议行必须勾选，未勾选时在协议行下方提示「请先阅读并同意《用户协议》和《隐私政策》」，不会打开邀请码或邮箱表单。用户确认协议正文和链接后补，当前点击链接只显示「页面准备中，稍后开放」。
2. 邮箱登录保持次入口和弹窗形态；独立的绑定邮箱页不在本次改版范围，继续使用原界面。
3. 验证码采用 6 格输入；邀请码空值/超时/网络失败沿用原文案与重试逻辑。
4. 首页插画里的「手绘描边」「豆豆眼」小标注保留在设计稿和插画资产中，不在应用里重复绘制。
5. 用户确认登录控件只用系统字体，不新增字体、不使用设计稿里的手写字体；中文字形回退由平台系统字体提供。
6. 真机反馈修正（2026-12-23）：手机主按钮由 60 dp / 19 sp 收到 52 dp / 17 sp，操作区最大宽度 320 dp；邮箱圆形入口 54 → 48 dp、标签 12 sp。协议错误提示占用固定预留位，出现时主按钮和邮箱入口不位移，并上移到协议文字下方约 6 dp；协议文字与提示统一为 11.5 sp。勾选圆圈与协议文字保持设计稿 7 dp 的视觉间距，点击区仍为 48 dp。
7. 协议链接去掉下划线，改为加粗深色字（设计稿中的下划线不再用于实现）；普通协议文字仍为较浅的墨色，错误提示保持珊瑚红。
8. 平板端（2026-12-23 确认）：取消左右分栏，改为与手机一致的整屏结构；使用 800 × 1280 平板插画，插画主体与工具约 1.7× 放大，底部操作区按画板整体缩放（控件系数 0.75–1.35）。手机端和平板端共用同一套勾选、错误预留与链接规则。
9. 单色斜光最终版（2026-12-23 确认并接入）：手机按钮尺寸与位置保持不变；平板竖屏主按钮改为 `448 × 60`、19.5 sp，邮箱 `52 dp`、13.5 sp，协议 13.5 sp，操作区按新画板重排；横屏新增 1280 × 800 整屏构图，保留竖屏上下次序与工具相对位置，操作区居中置底、不分栏，按钮尺寸不变、间距略收紧。单色斜光底色与插画一起烘焙为三套整屏 WebP 资产。

## 应用资产与来源

- **手机整屏插画** `assets/login/pi_login_world.webp`：由 `glow-phone.html?theme=beamsingle&art=1` 按 390 × 844 逻辑尺寸 @4x 渲染（1560 × 3376），转高质量 WebP。整屏烘焙了单色斜光纸底、插画、工具和纸纹，控件/状态栏/手势条由系统或 Flutter 原生绘制。源渲染见 `screens/@beam-phone-art.png`。
- **平板竖屏整屏插画** `assets/login/pi_login_tablet_world.webp`：由 `glow-tablet.html?theme=beamsingle&art=1` 按 800 × 1280 逻辑尺寸 @2.5x 渲染（2000 × 3200），转高质量 WebP；源渲染见 `screens/@beam-tablet-art.png`。
- **平板横屏整屏插画** `assets/login/pi_login_landscape_world.webp`：由 `glow-landscape.html?theme=beamsingle&art=1` 按 1280 × 800 逻辑尺寸 @2x 渲染（2560 × 1600），转高质量 WebP；源渲染见 `screens/@beam-landscape-art.png`。它保留竖屏的上下次序和工具相对位置，只按横屏比例重排。
- **信封圆形入口** `assets/login/pi_login_mail.svg`、**输入框信封前缀** `assets/login/pi_login_envelope.svg`：由设计稿中的手绘信封重画为独立矢量图标，viewBox 分别为 64×64 与 24×24；入口当前按布局显示为手机 40 dp、平板与横屏 52 dp，输入框前缀 17 dp；分别由 `PiLoginHome` 和邮箱输入框使用。可由 `make_app_assets.py` 与 `make_envelope.py` 重建。
- **便签 π 涂鸦** `assets/login/pi_login_note_default.svg`、`pi_login_note_happy.svg`、`pi_login_note_curious.svg`：viewBox 300×250，应用显示 64 × 56 dp；由已确认的云朵路径生成，用于三张便签的右上角。`make_app_assets.py` 可重建。
- **胶带与圆形勾选框**由 Flutter `CustomPainter` 绘制，不新增图片。
- 旧版登录云景动画已移除：`lib/widgets/pi_login_scene.dart`、`shaders/pi_login_sky.frag`、`assets/login/cloud_*.webp`、`assets/login/daylight.webp` 与旧入口图 `assets/login/pi_login_icon.jpg` 均已删除，pubspec 不再声明。
- 字体：设计稿使用文楷、Noto 与 Ink Free 展示；应用内所有按钮、标题、输入和说明都用系统字体，没有新增字体或字体资源文件。

## 实现与验证

已修改：`lib/widgets/pi_login_home.dart`、`lib/widgets/pi_login_form.dart`、`lib/widgets/pi_login_style.dart`、`lib/pages/pi_login_page.dart`、`lib/pages/email_login_page.dart`，以及相关测试、素材声明和三套整屏插画资产。手机竖屏为单色斜光整屏插画并保持现有按钮尺寸；高度不足的竖屏手机和手机横屏使用可滚动紧凑布局（π 云朵 + 控件）。平板竖屏使用 `800 × 1280` 单色斜光整屏插画，主按钮 `448 × 60`、邮箱 `52 dp`，控件随画板缩放（0.75–1.35×）；平板横屏使用独立 `1280 × 800` 构图，保留竖屏上下次序，操作区仍居中置底、不分栏。

- 本地自动化：`flutter analyze` 针对改动文件无报错；`flutter test test/pi_login_page_test.dart`、`test/pi_login_flow_test.dart`、`test/pi_account_page_test.dart` 通过（14 个用例）。测试已覆盖协议错误出现时按钮/邮箱矩形不变、勾选圆圈与文字间距 7 dp、提示贴近协议文字且与协议文字字号相同、协议链接无下划线且为加粗深色字；平板用例覆盖 800 × 1280、1200 × 1920、1280 × 800 和 1728 × 1080，验证竖屏/横屏素材、居中操作区、平板按钮尺寸；手机用例固定主按钮 320 × 52，确认手机按钮保持现状。
- 本地渲染对照：用 Flutter 测试渲染器输出 390 × 844 手机（含未勾选错误态）、320 × 568 小屏、800 × 1280 平板、1280 × 800 平板横屏的首页，以及邀请码、邮箱入口、验证码状态截图到 `.codex-artifacts/login-sketchbook-2026-12/`，确认按钮位置、六格验证码、弹窗模糊、整屏平板与紧凑布局。测试渲染器不加载 Android 系统中文字体，部分按钮/链接文字在测试截图中显示为占位框；已核对布局和交互，真实系统字体的字形与字宽仍待真机确认。
- 未执行：真机运行、真实邀请码/邮箱请求、系统字体回退、平板真机手势，以及非 16:10 横屏比例下的留边/铺满策略。
- 本次仅客户端改动，`server deployment not needed`。

## 待确认

1. 《用户协议》《隐私政策》正文和链接。
2. 手机/平板真机上的系统字体字形、字宽、底栏/状态栏安全区和键盘避让。
3. 邮箱入口在真机上的粘贴与系统一次性验证码自动填充。
4. 非 16:10 平板横屏比例下，当前 `BoxFit.contain` 的留边是否需要改成其他策略。
