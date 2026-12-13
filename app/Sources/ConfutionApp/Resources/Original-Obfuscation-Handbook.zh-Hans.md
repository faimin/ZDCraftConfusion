# 原版混淆与重构策略手册

整理日期：2026-12-12；修复边界更新：2026-12-13。对象：Confution 3.0.0 macOS arm64。用途：集中查阅我们已经分析出的规则、参数、策略和证据，不把重建版的改进当作原版功能。

## 阅读方法与证据范围

**已观察**：来自原程序常量、原生指令、已保存的反编译结果或参考画面。**推导**：结合指令与常量得出的规则，尚未用原程序运行差分证明。**未知**：证据不足，保留问题。**重建扩展**：我们另行实现的行为，不属于原版策略。

外层程序是打包启动器，入口为 0x10000a2d8；业务来自内层 Nuitka 可执行体。内层 SHA-256：969f10a67b5c8fddb5b5d3b59b4b38a7824a15a6a57c13de3f36d091230e884d。常量段的虚拟地址 0x101dc8000 对应文件偏移 0x1d20000。分析包括早期 Ghidra 结果和后续寄存器级 lifter、ARM 指令与常量解码；后者不等于恢复了原始 Python 源码。

本文汇总**已分析内容**，不是“原版全部算法已恢复”的声明。提示词要求不等于模型一定遵守；通过编译不等于行为等价。后续新增证据应更新本文，不应恢复已被否定的早期猜测。详细证据台账为 MECHANICS.md、PROCESSOR-EVIDENCE.md、RENAME-EVIDENCE.md、POD-EVIDENCE.md。

## 1. 功能地图

| 功能 | 已分析的策略 | 主要原版入口 |
| --- | --- | --- |
| 全量与增量重构 | 源文件筛选、注释处理、符号/URL保护、五方向重构、八领域命名、分块、校验 | find_source_files 0x100c1c048；PromptGenerator 0x100ec9018 |
| Flutter | Dart 筛选、公开接口保护、私有结构重组、分析器校验 | find_dart_files 0x100b5f430；FlutterPromptGenerator 0x100ea65c4 |
| Swift 类重命名 | 类/结构体提取、系统名排除、七种生成策略、八词库、映射替换 | extract_class_names 0x100ca6730；generate_random_name 0x100c98df0 |
| OC 方法混淆 | 方法与 selector 提取、访问器和 IB 保护、上下文替换、逆向映射回滚 | _safe_replace_method 0x100c5ac30 |
| Pod 改名 | 三种命名方式、本地目录/依赖/导入/工程引用同步、反向改名 | execute_rename 0x100bff014 |
| 代码注入 | 五级复杂度、注入比例与位置、不透明谓词、控制流平坦化 | base_strategy.__init__ 0x100443498 |
| 数据隐写 | 哈希、压缩、重复密钥 XOR、有序分片、轮询载体、CRC 与恢复 | prepare_payload 0x1004b7cb4；_allocate_chunks 0x101c71154 |
| 代码切换 | 备份/临时版本正向、逆向与自动切换（静态推导） | _start_code_switch 0x1016c6c2c；process_files 0x101978b34；见下节 |

## 2. 扫描、黑名单与增量范围

原生扫描递归遍历目录，仅接受大小写敏感的 .m、.mm、.swift 后缀，再对相对路径应用黑名单。AI 扫描不包含 .h；头文件会用于接口保护等其他流程。没有发现早期重建曾设置的 20,000 文件、10 MiB 单文件、200,000 条目或 64 MiB 总量限制，不能把这些限制当作原版参数。os.walk 默认不跟随目录符号链接是推导结论。

默认黑名单八条：

```text
.*\.test\.(m|h|swift|mm)$
.*/build/.*
.*/DerivedData/.*
.*/AMDebugTool/.*
.*/TLPhotoPicker/.*
.*/MMNetwork/.*
.*/LMBetaModule/.*
.*/LMLogModule/.*
```

快捷添加另提供 Pods 规则 .*/Pods/.*。Pods 并非全量扫描无条件排除目录，是否排除取决于规则。跳过文件数默认 0。

增量配置的基础提交默认为空，起止索引默认均为 0。Git 重构配置还恢复出 max_workers=4、backup_enabled=true、auto_save_interval=5、backup_suffixes=[.bak]，源类型为 .m/.mm/.swift。这些是配置值，不是完整调度或进度恢复算法的运行证明。忽略项如下：

```text
Pods/ Carthage/ Build/ DerivedData/ .git/ node_modules/
*.xcworkspace *.xcodeproj .DS_Store
Source/CMAudioRoomBusiness Source/CMAudioRoomSDK
Source/AMDebugTool Source/MMNetwork Source/LMApplePayment
Source/LMBetaModule/LMBetaModule Amar/AppDelegate.m Source/LMDataModule
```

来源：find_source_files 包装器 0x100c1c048、主体 0x100c1c168；证据 ev_36d47f6ab57e1413ea582ece75d257d30c1a0a660206b84b587794dd1bdf27d3、ev_50af5c7a4798156bd2511c706fb72a9aba49533f1493201a7916e46634d10dbf；配置常量见 MECHANICS 台账。

## 3. 原生 AI 重构的五方向与八命名领域

文件方向 = int(完整 MD5(路径) 的十六进制摘要, 16) mod 5；命名领域 = int(完整 SHA1(路径) 的十六进制摘要, 16) mod 8。不能只截取摘要前几个字节。路径输入改变可能改变选中的策略。

| 方向 | 重组手段概括 |
| --- | --- |
| 结构重组型 | 辅助类、私有协议、门面、构建器、按职责拆分的私有扩展 |
| 控制流变换型 | 映射分派、状态机、责任链、递归或迭代的等价变换 |
| 数据流重构型 | 中间数据容器、处理管道、上下文对象、数据传递与赋值重组 |
| 表达式变换型 | 分支与三元、布尔条件、字符串和集合构造、等价算术 |
| 设计模式注入型 | 观察者、命令、模板方法、代理、组合模式及调用链拆分 |

八领域依次为航海与导航、天文与宇宙、冶金与锻造、水利与流体、电子与信号、地质与矿物、纺织与编织、光学与折射。对应名词和动词见附录，不能与 Swift 类名生成的八词库混为一谈。

私有方法超过 8 行时要求拆成 2–4 个单一职责方法；超过 20 行时拆成 4–8 个原子方法。方法总数要求至少翻倍，每方法不超过 10 行有效代码。分支、循环、顺序步骤、参数构造、校验、回调、复杂条件与连续赋值分别提取；同时改变私有类型组织、控制流、数据传递和命名。它们是给模型的提示要求，当前不能声称由编译器强制保证。

新私有类型使用动词+名词+后缀；私有方法采用 _动词名词；变量采用有意义的复合词，避免原名及近义变体。可静态合并的字符串合并，纯打印语句置于 DEBUG 条件中。Swift 可在 guard/if、循环/集合操作、显式/尾随闭包、可选 switch、属性观察/私有 setter、lazy/延迟初始化间作等价转换；OC 可变换遍历、调度、访问器与集合/字符串构造。保持线程、生命周期、输出及可观察行为，不增加依赖、解释性注释或无效逻辑。

保护范围包含系统与第三方 API、头文件公开接口、Swift public/open、getter/setter、反射引用（NSClassFromString、NSSelectorFromString、@objc）、宏与枚举值、协议必需方法、模型字段和序列化映射。允许重构的是私有实现。符号提取的全部复杂语法边界仍未证明等价。

来源：方向 0x100ec76c8；领域 0x100ec7f84；原生规则 0x100ec9018。重建版对 public extension、@objcMembers 作用域的保守保护是扩展，不反推为原版实现。

## 4. 注释与敏感数据处理

原生注释处理覆盖 .h/.m/.mm/.swift，扫描时保留单双引号字符串、转义和 OC 字符串，去除行注释与块注释；连续空行按 \n\s*\n 压成两换行并去除首尾空白。preserve_copyright、preserve_license 默认均为 false。启用时仅检查开头第一个块注释，匹配 copyright/© 或 license/mit 后保留，并以两个换行接正文。“保留重要注释”函数实际原样返回，没有额外算法。

URL 保护的 19 个 scheme：

```text
https http ftp ftps goto app deeplink universal file data blob tel mailto sms
itms itms-apps itms-appss market intent
```

全部要求 ://，包括 tel 与 mailto，匹配不区分大小写。优先级：NSString stringWithFormat:、Swift String(format:)、Swift 插值、普通 OC 双引号、普通双引号、单引号、URL(string:)。按捕获组1定位、去重重叠的相同范围，再从右往左替换；最右边的新 URL 取得 «U1»。相同类型和基础 URL 可复用映射。

前三类格式化表达式会保留格式后缀。占位识别包括 % 格式、Swift 插值和花括号表达式，切分点为首个占位前最近的 /、?、& 或 =。例如格式化 URL https://example.test/api/%@/info 可保护为 «U1»%@/info；普通字面量即使有 %@ 也整体遮蔽。原始占位正则为：

```text
%[@diouxXeEfFgGaAcspnld%]|%\d*[diouxXeEfFgGaAcspnld]|\\\([^)]+\)|\{[^}]+\}
```

原版 URL 与字符串计数分开，映射字段为 anchor/data_type/original_value/context/format_suffix/file_path，持久化位置为 log/sensitive_mappings.json。_protect_strings 实际不修改输入、返回计数 0；不存在已证明的通用密码或任意字符串遮蔽规则。原版有后缀感知的还原路径；异常或被模型改动的后缀仍待差分验证。重建版映射仅驻留内存，缺失锚点时拒绝候选是额外保护。

来源：注释 0x100e52d48/0x100e53fd0/0x100e57250；URL 0x100e7e7a4、格式切分 0x100e85d18、映射复用 0x100e86aec、字符串 no-op 0x100e87fcc、还原 0x100e89328。关键证据：ev_65a2cf25d2f8240c244301ff1a97c81c9738f18162c1738ed8632372749f7c4f、ev_afe7ff9a6887958b065094b815152627ccf392e385ff872cc67a9cdc1dbbb273；其余完整 ID 见 PROCESSOR-EVIDENCE。

## 5. Token、分块、响应与编译校验

原版使用 tiktoken 的 o200k_base 计数；不可用时按 Unicode 标量数整除 4 回退。原生文件的 token 数严格小于输入限额才走整文件路径；Dart 输入上限默认 50,000。原版采用语言声明边界进行分块；Swift、OC、Dart 的精确边界、碎片上下文和合并次序仍未完整恢复。重建按 SourceKitten 声明/完整 OC 方法/Dart 声明原位合并，不截断过大声明；不能据此宣称完全对齐。

原生响应可从代码围栏提取，“保持/保留”类响应可能沿用输入。Dart 优先 dart 围栏，再通用围栏，再以 import/class 开始的直接源码。智能体的严格完整源码交付是重建扩展，不是原版响应协议。

编译器只在项目顶层找第一个 .xcworkspace，否则第一个 .xcodeproj。xcodebuild 的 scheme 查询超时 30 秒；优先 Debug、Release、项目名精确匹配（忽略大小写且排除 Pods-）、包含项目名且无连字符的非 Pods- 项、无连字符的非 Pods- 项、第一项；查找失败/无结果回退 Debug。

构建使用 Debug、-sdk iphonesimulator、-destination generic/platform=iOS、项目内 DerivedData、-quiet、COMPILER_INDEX_STORE_ENABLE=NO、build。SDK 与 destination 的组合确实出现在原版，不能替换成推测的模拟器目标。编译进程超时 3000 秒；共享锁串行校验，临时 .temp/.original 换入候选、构建后还原，编译日志最多取 stderr 前 1000 字符。锁本身的精确等待上限未知。

没有顶层工程时原版记录跳过并返回 True，不等于完成构建验证。有构建命令但 xcodebuild 不可用则失败。Dart analyze 超时 60 秒；命令缺失时可跳过，存在且分析失败时拒绝。

原版会先把生成的重构内容写入完整源码路径追加的 `.bak` 文件；编译失败仍返回失败，原文件还原，日志提示保留结果供人工检查、修复后重试。因此对齐原版不等于忽略构建错误。依据 `_validate_and_write` @0x100c30824、`process_single_file` @0x100c26944，常量偏移0x22e43db/0x22e4482；既有反编译证据 ev_e7e0ed9cb9cec0d9eb00fa555c3a21e0fa464f54a695fc9922384712ed7e5d9a、ev_06a7651a4261c29e154733e2ef1857da33f6af466c219c89598ec45394657edf。本轮新伪代码请求均等待300秒后超时，此项是静态推导，未做原版运行差分。

原生管理器在编译处理器未启用时返回 True，启用后采用工程编译结果。重建曾额外用单文件 `swiftc -parse` 或近似括号检查提前拒绝，此独立门槛已移除；关闭编译或缺工程时保留未验证候选，不保证源码可编译。依据同函数的处理器分支及 ev_a6f8a88ee26b11af9b05b44c6ca56a8b4229164f1d05b8dc60cad8deb0551455。Flutter 的 Dart analyze 判定保持原路径。

来源：tokenizer 0x101ba02bc/0x101ba15e4；原生分块 0x100c2d4ac；Dart 响应 0x100b783e0、分析器 0x100b7b800；工程 0x100e5d9c8、scheme 0x100e60fd4、校验 0x100e67b8c。缺工程返回 True 的指令证据 ev_cf0d1787c091cef4dfabe1ebbb11af2c982ce4dfec9c4f14fcd282876eab8879。

## 6. Flutter / Dart 专属策略

递归收集 .dart 并应用黑名单；跳过目录：ios、.pub、build、android、.idea、linux、test、.pub-cache、.git、macos、.vscode、integration_test、windows、.dart_tool、web。已分析的跳过判断还包括 .g.dart、.freezed.dart、内容以 part of 起始，以及首个非空行以 //、import、export、part 起始的条件；这些条件在具体调用路径中的全部覆盖仍未用原版运行验证。

声明识别涵盖带注解、abstract 的 class/mixin/extension。保护无下划线前缀的公开 API，build/initState/dispose/setState 等生命周期，@override，toJson/fromJson/toMap/copyWith 等序列化、模型字段/@JsonKey、import/export/part。只重组私有类、方法、mixin、extension 和闭包内部；可用辅助类、工厂、构建器、责任链、状态机、表驱动、早返回和私有值对象。私有类型取主类 2–3 个特征字母作前缀。Dart 不套用原生“方法翻倍/10行”要求，也不套用原生注释清理。

来源：find_dart_files 0x100b5f430/0x100b5f560；_split_code 0x100b71840；Dart 规则 0x100ea65c4。Dart splitter 的进一步 Ghidra 查询曾两次等待 300 秒超时，未凭超时补造精确算法。

## 7. Swift 类/结构体重命名

使用 sourcekitten structure --file，递归读取 class/struct 节点；默认最小名称长度 7，排除全大写名称。原版没有正则提取兜底，命令失败仅记录并跳过文件。默认前缀 MC，默认命名策略 mixed。

系统类型排除不是“有 UI/NS 前缀就全部排除”：先匹配精确名称表；长于2字符的已知系统前缀直接排除；短前缀还需余部首字母大写，且含 View/Controller 等类型词。完整表见附录。替换按旧名长度降序、完整名称边界执行，import/#import/@import 行保留。

| 策略 ID | 中文名称 | 已推导的组合规则 |
| --- | --- | --- |
| ios_standard | iOS标准风格 | 业务域 + iOS后缀，缺词表时走旧组合回退 |
| ios_descriptive | iOS描述风格 | 有业务域时以概率 <0.5 选形容词+业务域，再以 <0.7 添加后缀；否则标准风格 |
| professional | 专业技术风格 | 技术词后以 <0.5 选名词，否则 iOS后缀；无后缀用 Handler；不是固定三词 |
| mvvm_style | MVVM架构风格 | 业务域 + ViewModel/View/Model/UseCase/Repository/Coordinator |
| creative | 创意风格 | 动物与颜色合并池均匀选一词 + iOS后缀，缺后缀用 Handler |
| mixed | 混合风格 | 1…100 抽签，标准35、MVVM25、描述15、专业15、简洁7、创意3 |
| simple | 简洁风格 | 技术词 + Helper/Loader/Saver/Maker/Builder/Handler/Fetcher/Sender/Parser/Writer/Reader/Cleaner；缺技术词用 Data |

前缀原样连接；一般词首 Unicode 标量大写、其余小写（API→Api），iOS 后缀保留内部大小写。未知策略退回 mixed。标准风格缺域/后缀时，从 nouns/adjectives 非空词表不重复抽词表，抽 2–3 个并受可用表数量约束，各取一词拼接；无词可用时回退“1个大写ASCII字母+8个ascii_letters”。其它策略缺词时的回退链见 RENAME-EVIDENCE。

**混合 MVVM 分支的已推导原版缺陷**：0x100ca05c4 无参调用一个仍要求 strategy_config 的绑定方法，外层捕获异常后走九字母回退。因此抽签36…60的25%分支推导为随机回退；直接选择 mvvm_style 正常传入六后缀配置。这是指令/常量推导，没有原版运行差分证明。

八词库文件：ios_suffixes.txt、business_domains.txt、nouns.txt、verbs.txt、adjectives.txt、tech_terms.txt、animals.txt、colors.txt。逐行 strip、过滤空行、保留顺序/大小写/重复项；只给缺失文件写默认内容，已有空文件保留为空。词表条数依次为 83/111/83/85/67/80/42/38，完整内容见附录。重复 Repository、Resource、Stream、stable 会影响抽样权重，不能去重。verbs 虽存在，但七种具体生成策略不使用它。

来源：提取 0x100ca6730、树遍历 0x100ca8088、系统类型 0x100cab610、替换 0x100cb6550；生成 0x100c98df0，七策略主体 0x100c9a4b0/0x100c9b1cc/0x100c9c2f4/0x100c9d31c/0x100c9df3c/0x100c9f7c4/0x100c9eb8c；大小写 0x100ca2e24；随机回退 0x100ca3c44；词库初始化 0x100c90288、读取 0x100c92908。词库指令证据 ev_128afaeb0f0af0a5d2508380ef47bc3af5712b35461e16616f7d5b0f46d98557。任意自定义策略和完整 Python 随机序列未恢复。

## 8. Objective-C 方法名混淆

处理源类型 .m/.h/.mm/.pch；默认生成前缀 method。自动扫描默认过滤 init、set、get、test、_ 前缀。扫描方法声明、@selector、performSelector；方法正则的第一捕获组为名字，多段 selector 后续组参与安全判断：

```text
[-+]\s*\([^)]+\)\s*(\w+)(?::\s*\([^)]+\)\s*(\w+))?
@selector\s*\(\s*(\w+)(?::\s*(\w+))?\s*\)
performSelector\s*:\s*@selector\s*\(\s*(\w+)(?::\s*(\w+))?\s*\)
```

在生成映射前保护属性 getter/setter 配对、IBOutlet/IBAction，包含跨头文件分析。替换匹配声明、消息发送、点语法和 selector 上下文，不能任意替换同名字串。回滚使用原映射反向操作。更复杂的宏、反射和语言语法不因此自动获得等价保证。

来源：_safe_replace_method 0x100c5ac30；属性/IB分析 0x100c40dac/0x100c42c54/0x100c48ee8/0x100c4a2f8；访问器配对 0x101c6f610。关键证据 ev_192e86b09d8ae85ef408d5adaf51c801be4c2d5b36e5b3d4f5390fe19c0c99b0。重建补充的指针名称、自定义访问器保护是保守扩展；完整随机方法名格式未在现有证据中建立。

## 9. 本地 Pod 改名

智能生成只有添加前缀、添加后缀、替换部分字符三种，对原 Pod 名直接操作；不是从词库生成全新名称。只改选中的本地 Pod，远端依赖不属于本地源改名对象。

本地源路径替换旧名片段；若未改变路径，则改为同级新名目录（../Vendor/Legacy→../Vendor/Modern）。已安装 Pods/Legacy→Pods/Modern 是另一步。子目录仅精确同名时改名；源码文件基名包含旧名即可替换，支持 .c/.hpp/.h/.pch/.swift/.mm/.cpp/.m。

同步项目包括 Podfile 的 pod/pod_local 与本地 path、podspec 名称和依赖、prefix_header_contents、PCH、Swift/OC imports、-Swift.h、工程与 xcconfig 路径。MDPBindSwiftService 和 MDPBindGoto 仅替换第三个 Pod 参数，第二个 Swift 类参数保留。全项目处理跳过 .git、Pods、.svn、Carthage 和 .framework/.xcframework/.bundle。Podfile 中注释保持；已观察到针对 def…end、Ruby 大写变量与拼接路径的解析，但完整动态 Ruby 语法尚未恢复。execute_rollback 为反向改名。

来源：execute_rename 0x100bff014；rename_local_pod_source 0x100bf8924；目录比较 0x100bf391c；源文件包含匹配 0x100bf65d0；auto_generate_names 0x10181af18。关键证据 ev_790ab5fc1636953f82d867ec5c670c8752449dfb4177cad4a4506d1f1091889f。重建增加的碰撞预检、全备份事务、失败自动恢复和部分工程路径一致性规则不是原版已证实的事务实现。

## 10. 代码注入混淆

| 项目 | 原版已观察值/语义 |
| --- | --- |
| 复杂度 | 1…5，默认3；1单语句闭包、2条件分支、3循环/集合、4内存操作与屏障、5原子/复杂计算 |
| 注入比例 | 0…100%，默认30% |
| 位置 | 方法开始、方法中间、方法结束、随机位置、多个位置；默认方法开始 |
| 死代码 | 不透明谓词，用数学恒等式等构造 |
| 控制流平坦化 | 复杂度≥4生效；switch-case，case 以花括号包裹以规避变量声明跳转问题 |
| 随机化 | 禁用随机化时使用固定种子；具体种子值及全部抽样规则未知 |
| 主体文件 | Objective-C .m/.mm；预览选择器出现 .swift 不证明 Swift 注入已完整实现 |

策略说明还提到 volatile 与内存屏障防止优化。默认过滤正则八条：^preferred.*Instance$、^reuse.*Identifier$、^description$、^debugDescription$、^hash$、^isEqual.*、^copy.*、^mutableCopy.*；空行与 # 开头行忽略。

来源：base_strategy.__init__ 0x100443498、注入页面常量组；证据 ev_b425e23c682a9ffb8b9404644794dff8eacba54702637840e8a3498f6d4e2d01。**未恢复**：全部具体模板、位置/比例抽样细节、随机种子值和完整平坦化变换。现有重建采用保守语法范围，不能把其模板当作原版全部注入策略。

## 11. 数据隐写

准备顺序：读取原始文件 → SHA-256十六进制摘要 → zlib(level=6)压缩 → XOR。XOR 字节公式为 b XOR keyBytes[i mod keyBytes.count]，keyBytes 来自密钥 UTF-8，不是固定0x5A。空密钥在管理器层用 token_hex(16) 生成32位十六进制字符串。版本默认1.0.0。

有序分片，不打乱。核心默认65,536字节；界面可选2/4/8/16/32 KiB，默认4,096字节。分片按载体序号取模轮询均匀分配，不是装满第一个载体。

```text
8字节标记 DE AD BE EF 53 54 45 47
+ BE32 总分片数 + BE16 本载体分片数
+ (BE32 分片ID + BE32 长度 + 数据) × 本载体分片数
+ BE32 CRC32(payload)
```

载体保持原始数据，负载写在末尾，并检测旧标记。提取校验负载、按 ID 收集，缺片报错；按 ID 排序拼接→XOR→zlib解压。清单 magic=STEG_V2，含时间、压缩/加密状态和载体信息。ChunkInfo 包含 chunk_id/carrier_path/carrier_type/offset/size/checksum。

管理器安全扩展名 .json/.dat/.mp3/.bin/.plist/.lottie/.mp4/.svga，跳过 xcassets。界面扫描另支持 .png/.jpg/.jpeg/.webp/.gif，共13类，按 high/medium/low 分级；PNG/JPG/JPEG 及 xcassets 中的载体为低安全，打包可能丢失附加数据。“仅安全”选择 high 且不在 xcassets 的项。UI容量是载体大小之和，未发现比例系数；具体容量语义为推导。

来源：prepare_payload 0x1004b7cb4、split_data 0x1004b9528、_xor_encrypt 0x1004c274c、create_carrier_payload 0x1004ba560、embed_to_file 0x1004bc26c、scan_carriers 0x100c71038、_allocate_chunks 0x101c71154、_generate_loader 0x100c82578。分配证据 ev_c0a4ba0946fe44790ca5848b3f683c76397567cea81a9add163a485f0c798c99；载荷证据 ev_99f6de724d942565ec169c439324942a9af730e327eba752949b5d6fcc307028。运行时加载器的完整语义仍未验证。

## 12. AI 请求、调度与失败规则

原版四服务商展示为 Google Gemini、OpenAI 兼容、OpenAI、Other；其中专用服务名称按用户要求匿名化为“OpenAI 兼容”，不代表原始字符串。原版默认配置面板选择该兼容服务；当前应用新增配置使用通用自定义入口，保留已有配置的地址与密钥。输入上限默认30,000，面板输出上限默认32,000；实际请求使用 temperature=0.3、输出token=8192，不能把面板默认数误认为每次请求的实际值。超时默认300秒，并发配置夹紧1…30。

make_request 本身不循环重试；重试在原生与 Dart 调用方，每块最多3次，基础等待2秒，三次尝试之间的等待为2秒、4秒。扩展到更多尝试时的精确公式未知。Flutter显式处理429；成功状态200。HTTP会话适配器还有底层 Retry(total=2)，与上层三次尝试不同。

默认负载策略为权重轮询，另有随机选择。权重轮询按 current/weight 最小者选择，再令 current+=1，是从局部变量/指令推导；完整文件调度尚未等价验证。每API维护60秒时间戳队列，rate_limit缺键回退60次/分钟；面板默认值是1次/分钟，两者不能混淆。权重范围1…10；并发默认1。

连续失败5次警告，15次自动停止；成功会重置连续失败。15来自两个管理器初始化的 max_consecutive_failures 常量赋值，不是早期估计10。失败文件的编译成功路径移除对应条目。全量页面的开始按钮位于执行控制，不在基础配置。

来源：make_request 0x1004aab44；调用方0x100e405f4/0x100b74448；权重0x1004a3f98；限流0x1004a7ae0；session0x10049f44c；失败记录0x100c18dd4/0x100b7cc10；初始化0x100c0d654/0x100b5d384；执行页0x101697bcc。15次阈值证据 ev_1d93a6a00a2e02f151f5c2cc98339e494be6bb634866a17f00e3bc3e8d213b85、ev_db2f27906b29204eaecd0716117e4bcc0b818f337bd1e19f961a42124cfdd9d9。

## 13. 与重建版的区别及待查清单

本机智能体/本机GGUF/Ollama/LM Studio、更多云服务、Full access、模型与档位选择、统一设置、手动单配置执行、严格智能体结果验收、候选确认写回、完整事务备份、有限碰撞重试等是本构建扩展。原版多API权重轮询不等于当前用户显式选择单一智能体的交互。Swift随机源不复现Python的同种子序列。不要用本构建测试结果替代原版证据。

2026-12-13安全修复：当前仅DAT/BIN载体标记安全，JSON/PLIST/Lottie/SVGA禁止尾部追加；媒体仍有格式/打包风险，前述原版扩展名列表仅作证据保存。提取额外检查CRC、分片齐全唯一和清单摘要/大小，避免损坏或缺片被当作成功。HTTP输出预算现取用户配置且最多8192，并拒绝明确截断；原版固定8192的描述保持历史含义。去注释保留token间隔和换行、Swift嵌套注释/raw字符串保护、URL锚点防碰撞也属于重建安全修复。

构建暂存的持久原文恢复、外部编辑冲突保护、可取消后台转换、ACP非阻塞传输和确认退出、摘要校验的跨会话继续进度，以及代码切换排除恢复目录，均是本构建新增或修复的安全行为。完整修复清单见项目文档“审查问题修复记录”；不能据此声称已恢复原版崩溃恢复或调度算法。

失败列表勾选/刷新保留/仅重试所选/原项目关联，是2026-12-12按用户要求修复的本构建行为；没有新证据就不能写成原版持久化或队列实现。

仍待验证：精确大文件分块与合并；完整多API调度；URL后缀异常；符号保护复杂语法；Swift任意自定义策略、Unicode及随机分布边界；动态Ruby Podfile；注入全部模板/位置抽样/平坦化；CodeSwitchWorker复杂失败边界与隐写加载器完整逻辑；原程序与实际工程运行差分。部分Ghidra调用已超时并记录，不把“未读到”当作不存在。真实账号模型、完整原版运行等价和全页面最小窗口表现也未全面实测。

## 附录：已恢复的词表与排除表

以下数据保留原顺序、大小写和重复项。它们是策略数据，不是原程序源码。

### 八领域命名词汇

来源：PromptGenerator 0x100ec7f84 的已恢复领域数据；不是 Swift 类名八词库。

航海与导航：

名词：Beacon Compass Helm Anchor Voyage Meridian Harbor Rudder Stern Bow

动词：Navigate Chart Steer Dock Traverse Moor Sail Pilot

天文与宇宙：

名词：Nebula Quasar Orbit Pulsar Zenith Eclipse Corona Asteroid Parallax Apogee

动词：Observe Calibrate Align Radiate Gravitate Oscillate Converge Refract

冶金与锻造：

名词：Anvil Crucible Ingot Alloy Forge Temper Slag Smelter Quench Bellows

动词：Forge Smelt Anneal Harden Weld Refine Mold Cast

水利与流体：

名词：Conduit Valve Reservoir Turbine Sluice Aqueduct Basin Weir Flume Spillway

动词：Channel Regulate Divert Siphon Irrigate Drain Cascade Pressurize

电子与信号：

名词：Circuit Transistor Capacitor Inductor Relay Oscillator Amplifier Diode Resistor Modulator

动词：Modulate Amplify Rectify Filter Attenuate Multiplex Decode Transduce

地质与矿物：

名词：Stratum Mantle Tectonic Basalt Geode Quartzite Moraine Caldera Schist Obsidian

动词：Excavate Erode Deposit Crystallize Fracture Compact Stratify Metamorphose

纺织与编织：

名词：Loom Spindle Warp Weft Bobbin Shuttle Fiber Skein Spool Selvage

动词：Weave Spin Braid Knit Felt Dye Spool Card

光学与折射：

名词：Prism Lens Aperture Spectrum Photon Focal Grating Mirror Collimator Chromatic

动词：Refract Diffract Polarize Collimate Focus Scatter Reflect Disperse

### Swift 内置八词库全文

来源：0x102395ec1 常量字典，初始化 0x100c90288。保留重复词，不排序。

iosSuffixes（83项）：

```text
Controller ViewController View Cell TableViewCell CollectionViewCell Manager Service
Handler Coordinator Router Navigator Presenter Interactor UseCase Repository
DataSource Delegate Provider Factory Builder Configurator Assembler Module
Worker Helper Utility Extension Protocol Model ViewModel Store
State Reducer Action Middleware Adapter Transformer Mapper Converter
Parser Serializer Validator Formatter Calculator Animator Transition Layout
Constraint Style Theme Appearance Configuration Observer Publisher Subscriber
Listener Notifier Dispatcher Cache Storage Database Persistence Repository
Gateway Client Server Connection Session Request Response Task
Operation Queue Scheduler Timer Monitor Logger Tracker Analytics
Reporter Debugger Profiler
```

businessDomains（111项）：

```text
User Account Profile Auth Login Register Password Home
Feed Timeline Stream Content Media Image Video Audio
Message Chat Notification Push Alert Banner Toast Payment
Order Cart Checkout Product Catalog Inventory Search Filter
Sort List Grid Detail Preview Settings Preference Option
Config Feature Permission Network API Endpoint Resource Data
Cache Sync Location Map Route Navigation Direction Place
Social Share Like Comment Follow Friend Contact Document
File Folder Upload Download Export Import Calendar Event
Schedule Reminder Task Todo Note Wallet Transaction Balance
Currency Exchange Transfer Report Chart Graph Statistic Metric
Dashboard Summary Theme Style Font Color Icon Asset
Resource Camera Photo Gallery Album Scan Capture Record
Player Playback Stream Buffer Codec Format Quality
```

nouns（83项）：

```text
manager controller service handler processor builder factory validator
parser formatter converter transformer repository gateway client server
engine driver adapter wrapper monitor tracker analyzer calculator
generator provider helper utility container registry cache storage
database coordinator navigator router presenter interactor usecase dispatcher
publisher subscriber observer listener notifier loader fetcher sender
receiver encoder decoder serializer authenticator authorizer verifier inspector
scanner detector composer renderer painter drawer animator transitioner
scheduler executor runner worker operator performer mediator proxy
decorator facade bridge strategy template iterator visitor memento
prototype singleton flyweight
```

verbs（85项）：

```text
create build make generate produce construct assemble process
handle manage control execute perform run update modify
change transform convert parse format validate verify check
test monitor track analyze calculate compute evaluate resolve
configure initialize load fetch send receive encode decode
serialize authenticate authorize refresh sync cache store persist
compose render draw animate transition present display schedule
dispatch publish subscribe observe notify emit search filter
sort group merge split join combine register unregister
bind unbind attach detach connect start stop pause
resume reset clear flush purge
```

adjectives（67项）：

```text
smart quick fast rapid swift dynamic flexible robust
secure safe reliable stable efficient optimal advanced modern
latest enhanced improved extended custom generic specific global
local remote virtual abstract concrete complex simple basic
standard primary secondary default main core base root
internal external private public shared common unified native
hybrid legacy deprecated experimental beta stable persistent transient
cached lazy eager async sync reactive observable bindable
injectable configurable extensible
```

techTerms（80项）：

```text
data info meta config setup init core base
framework library module component element item object entity
model view context session state event action task
job queue stack tree graph node edge link
connection network protocol token credential permission scope role
policy schema migration transaction query cursor index endpoint
resource payload header body param stream buffer chunk
batch page offset limit snapshot diff patch delta
version revision hash pool channel socket pipe bus
hub bridge chain pipeline workflow flow process routine
```

animals（42项）：

```text
tiger lion eagle falcon hawk wolf fox bear
shark whale dolphin panther leopard cheetah jaguar python
cobra viper dragon phoenix griffin pegasus unicorn rhino
elephant buffalo stallion mustang raven owl condor crane
swan heron pelican lynx cougar puma ocelot bobcat
caracal serval
```

colors（38项）：

```text
red blue green yellow orange purple pink brown
black white gray silver gold bronze copper crimson
azure emerald amber violet indigo magenta cyan lime
olive navy maroon teal aqua coral scarlet ruby
sapphire jade pearl ivory onyx obsidian
```

### Swift 系统名称排除表

来源：_is_system_class 0x100cab610 的指令与常量。精确名称或前缀/余部条件满足才排除，详见第7节。

系统前缀（原常量记录45项，SK重复；重复项不改变排除结果）：

```text
UI NS CG CF CA AV CM CV
WK JS SK SCN MK CL PK SK GK
MTL MTK AR RK HK HM CK CD
NK VN NL ML CN EK MP PH
AS AU Swift Dispatch Combine OSLog os_ Foundation
Core Darwin Objective ObjC
```

精确名称（44项，精确名集合的原始迭代顺序不影响规则）：

```text
State SDWebImage Scene Set StateObject AFNetworking Published EnvironmentObject
Moya Identifiable Int SVProgressHUD Realm Optional FMDB MBProgressHUD
Kingfisher Comparable Array Alamofire Firebase ObservedObject SQLite Hashable
SnapKit FetchRequest Equatable Double View Float String AppStorage
App Dictionary Error Bool RxSwift Crashlytics RxCocoa Environment
ObservableObject Binding Result Codable
```

短前缀还须命中的类型词（20项）：

```text
View Controller Cell Button Label Image TextField TextView
ScrollView TableView CollectionView NavigationController TabBarController Alert Action Gesture
Recognizer Animator Transition Presentation
```


## 17. 代码版本切换（2026-12-12 补充）

**静态推导**：CodeSwitchWorker.process_files @0x101978b34、run @0x101976e08、should_ignore_path @0x101977a68。原版源码扩展为 .m/.swift/.mm，完整源码路径后追加 .bak/.tmp（如 File.swift.bak）。正向把源码移到 .tmp，再把 .bak 移到源码；逆向把源码移到 .bak，再把 .tmp 移到源码。自动模式按只有备份或只有临时版本决定方向。这是两个已有代码版本的轮换，不是候选导出位置配置。

默认忽略 .git、.svn、__pycache__、*.xcworkspace、*.xcodeproj、Pods、build、DerivedData、.dart_tool、.pub、.pub-cache。证据：常量0x10247c721（ev_ecce8d40d9b79bd65f8d912018672d5333acc8c128924324795dcc459c182a39），ARM字节（ev_ec8ecee793e142f5f775ee30823cf882247a82bf8a5b6deb95dbf8f75d57d1f3），正向日志（ev_097b1d2ba7af44361b710cb532ff3ed6340946cd6cc617afddce21848e14b11e）与逆向日志（ev_a095e50f96a5b06fb4ec2825fdd5becbb7bb4c9d6d4f80510bf9925137a8c1ad）。Ghidra伪代码请求等待300秒后超时，未进行原版运行差分；完整失败处理与特殊文件边界仍不能声称完全等价。

**重建扩展**：增加扫描、勾选、确认后执行；兼容本应用的 .confution-bak/.confution-tmp，额外排除 .build。若同时有原版和本应用的备份，使用已应用结果对应的本应用备份链，原版 .bak/.tmp 及失败历史保持不变；没有本应用备份时使用原版链，因此失败后重试成功可直接切换，无需手动整理旧文件。活动链的备份与临时版本同时存在、扫描后变化或活动文件是符号链接时拒绝切换，第二步失败回滚第一步，取消在文件边界进行。候选导出在执行控制的编译设置中单独配置。

## 18. 候选审阅与真实构建（重建扩展）

候选先查看逐行差异，勾选后应用；原文或候选变化必须重新预览。启用完整编译验证时，把所选候选一起暂存，实际执行构建并还原原文；真正编译失败不应用，覆盖前备份。执行控制→编译设置新增“查找工程并执行完整编译验证”，默认开启；“找不到工程时阻止接受候选”默认关闭。这与原版默认的“尝试编译，缺工程跳过并继续”一致，跳过明确标为未验证；此前重建默认强制构建通过的策略已更正。关闭主开关会跳过工程查找、实际构建及自定义命令，保留非空/交付与应用快照保护，不额外进行原生单文件语法拒绝。

失败结果保留到 `.bak`，失败列表支持只读差异预览；失败内容不进入通过校验的候选。已有备份不覆盖，改用唯一文件名并显示位置；写入失败时明确提示仅在本次会话可用，这是重建保护扩展。刷新保留结果，重试成功后移除对应会话记录，清空列表释放内存而保留磁盘备份。普通 `.bak` 仍可由用户在代码切换中明确执行版本轮换，失败预览本身不提供应用按钮。取消或没有交付源码的请求不产生虚假结果；没有增加未经证实的自动修复重试。

差异、原文件、候选结果和失败预览均使用不换行的原生代码视口，支持上下左右滚动、选择复制，保留正确行号与增删标记；长行不会只因初始位于屏幕外而失去横向可达范围。此为重建预览功能，不是恢复的原版机制。

自动发现源码祖先或嵌套工程，遇多个工程需指定；支持Xcode工程、Swift包、自定义构建命令及工作目录。原版仅有顶层查找事实，扩大搜索范围和主开关是用户要求的扩展；默认缺工程分支依据0x100e67b8c及ev_cf0d1787c091cef4dfabe1ebbb11af2c982ce4dfec9c4f14fcd282876eab8879的返回True指令推导，非原版运行差分。按真实平台选择构建目标不覆盖第5节记录的原版固定参数事实。配置版本5将旧版强制严格默认迁移回原版规则，保留工程参数；之后保存的新开关和严格选择会保持。

差异预览每份文本最多8MiB/50000行，选中原文缓存最多32MiB；大片重写使用线性整块增删而非平方矩阵。执行日志视口150点、保留最近262144字节；全局最多1000条，每条8192字节，智能体诊断每100ms合并发布。截断会提示，模型源码响应不受显示截断影响。这些均为本构建性能限制，不是原版混淆参数。


## 2026-12-12 成功应用后的清理（后续用户要求）

此前保留磁盘历史的记录为当时行为；当前在候选成功写入后，清理同一源码由本应用创建、带清理凭据且SHA-256未变的失败备份。每份新备份旁写入 .confution-failure.json，跨会话保留归属。仅成功生成候选、取消、应用失败、显式清空列表均不触发清理；其他文件、未标记旧备份、符号链接、手动修改的失败结果和 .confution-bak/.confution-tmp 不删除。清理出错只告警，不将已成功应用变为失败。此为用户要求的重建扩展，不是原版已验证规则。
