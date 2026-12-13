# Confution 机制参数表（逆向证据，已按反编译核正）

集中查阅已分析策略请阅读 [原版混淆与重构策略手册](Sources/ConfutionApp/Resources/Original-Obfuscation-Handbook.zh-Hans.md)（帮助页亦可阅读/分享）。该手册汇总本文与三份专题证据记录，保留证据强度和未知边界，本文继续作为参数与历史调查台账。

## 当前实现与验证边界（2026-12-11）

此表记录 recovered / derived 与本构建的 estimated 行为；存在常量或单元测试不代表与原版运行完全等价。
当前工作记录优先于下方历史轮次。反编译器部分调用降级为寄存器级 lifter，具体证据以
PROCESSOR-EVIDENCE.md、RENAME-EVIDENCE.md、POD-EVIDENCE.md 为准，不将推导称为恢复的 Python 源码。

| 机制 | 当前实现 | 原版地址或状态 |
|---|---|---|
| 文件方向 | 完整MD5摘要转整数后 mod 5；不截短摘要 | `0x100ec76c8` |
| 命名领域 | 完整SHA1摘要 mod 8，八领域词表 | `0x100ec7f84` |
| 原生重构规则 | 私有方法>8行拆2~4；>20行拆4~8；方法至少翻倍；每方法<=10有效行；保护外部API/头文件/反射/序列化 | `0x100ec9018` |
| Dart规则 | 保护公开API、生命周期和序列化；私有类型用主类2~3字母特征前缀；独立于原生翻倍规则 | `0x100ea65c4` |
| 注释与URL | 原生清理注释，Dart保留；19类scheme，按从右至左产生«U数字»，恢复格式后缀；缺锚点拒绝候选 | `0x100e53fd0`, `0x100e7e7a4`, `0x100e85d18`；缺锚点拒绝为本构建保护扩展 |
| 同一执行管线 | 全量、增量、Flutter与本机智能体使用同一预处理/提示/分块/还原/校验流程；智能体返回完整源码或编辑临时副本，实际修改经校验后进入候选 | 调用方 `0x100e405f4`, `0x100b74448`；本机副本为扩展 |
| Token计数 | o200k_base BPE；资源SHA见CREDITS.md；不可用时Unicode标量数整除4 | `0x101ba02bc`, `0x101ba15e4`；Swift实现有中英样例验证，非所有字符串差分证明 |
| 大文件 | `<输入上限`保持整文件；Swift按SourceKitten UTF8声明范围，Dart class/mixin/extension，OC完整方法；原位合并保留导入与外围类型；不可拆声明拒绝且不截断 | `0x100c2d4ac`；**estimated：具体边界/合并/碎片提示与原版未证明等价**，Dart splitter两次300秒超时 |
| 编译校验 | 原生源码交给工程编译器判定，不额外执行单文件Swift解析或近似括号拒绝；缺命令跳过且未验证，实际编译非零失败；列表超时30秒，编译3000秒；暂存后还原 | `_validate_and_write 0x100c30824`、`0x100e67b8c`；恢复冲突检查为扩展 |
| 缺环境 | 缺顶层Xcode工程按原版跳过并提示未验证；Dart analyze超时60秒，缺dart命令按原版跳过；存在命令但失败则拒绝 | `0x100e67b8c`, `0x100b7b800` |
| 返回代码 | Dart优先dart围栏，再普通围栏，再import/class起始源码；原生“保持/保留”响应沿用输入；本机编辑文件已是源码，不套用回复启发式 | `0x100b783e0`, `0x100e405f4`；本机适配为扩展 |
| Swift改名 | 七策略，精确八词表；混合35/25/15/15/7/3；描述概率<0.5、后缀<0.7；ASCII回退首大写+8字符；前缀原样拼接；导入行不替换 | `0x100c98df0`..`0x100ca3c44`, `0x100cb6550`；详见RENAME-EVIDENCE.md |
| OC改名 | 按原版声明/消息/点语法/selector上下文替换；跨头文件保护属性及访问器、IB绑定；支持常见*name写法和自定义getter/setter | `0x100c5ac30`, `0x100c40dac`, `0x100c42c54`；指针/自定义访问器和Swift继承作用域保护为保守扩展 |
| Pod改名 | 仅选中本地Pod；同步源码、安装目录、Podfile、podspec、PCH/导入、绑定第三参数及工程引用；子目录精确名，文件基名包含匹配 | `0x100bff014`, `0x100bf391c`, `0x100bf65d0`；详见POD-EVIDENCE.md |
| Pod事务保护 | 预检所有依赖名称/重叠/碰撞；全备份后修改，失败回滚；扫描排除.confution-backups | 本构建安全扩展；隔离样例验证，未运行真实项目pod install |
| 命名池耗尽 | 32次随机碰撞后，以生成名称加最小空闲正整数后缀，避免无限循环 | 本构建安全扩展；非原版常量 |

已知边界：HTTP模型和本机智能体按所选配置以1...30个文件并发，单文件代码块串行；独立GGUF进程仍逐文件执行，工程完整构建验证由原有锁依次执行。
文件队列与原版多API调度未证明完全等价（estimated）；注入算法保留保守语法限制，未证明随机位置与代码模板等价；
方法数量、拆分行数与命名领域属于给模型的提示要求，不是已证明能强制达到的输出指标；编译通过也不证明行为等价。
URL后缀异常边界、完整语法保护、自定义策略配置、Ruby Podfile复杂语法及CodeSwitch尚待进一步对照。
真实云端/智能体生成未在本轮调用；隔离样例不代表用户工程必然编译通过。本机Dart启动器因沙箱缓存写权限失败，
提权请求返回approval request failed；改用纯响应规则测试及隔离的分析器失败/恢复样例，未将真实Dart分析记为通过。

## 证据来源（本轮实际执行的反编译）

- 外层原程序 `/Users/Zero_D_Saber/Downloads/confution-3.0.0-macos-arm64`
  （Mach-O arm64，31,543,024 字节，SHA-256
  `aac8e91706308da0922fe0daa8f05788e8b9c9d204e49fefe8b8c92e28c49861`）已用
  `core_target_open` 打开（target `t_aac8e9170630`）。它只有 97 个原生函数，
  是 PyInstaller/Nuitka 启动器（含 ZSTD 解压函数），入口 `_main` 在
  `0x10000a2d8`（`native_functions_list` ev_75e1b4f37548e85af1a8578cf42b3b8b89176b512aa1d043d241f8aa53d86995）。
  对业务名（`find_source_files`、`make_request`、`split_data`、窗口标题、中文按钮等）做
  `native_strings_find` 均为 0 条——业务常量在压缩载荷里，不在外层数据段
  （ev_a648e8f770e9184f146795d4c75bbf1bb5c11b9f9e83f7cef8aefa8af7a35ff3 等）。
- 业务主体是外层内嵌的 Nuitka 编译可执行体
  `reference/analysis-input/confution-inner.bin`（40,035,296 字节，SHA-256
  `969f10a67b5c8fddb5b5d3b59b4b38a7824a15a6a57c13de3f36d091230e884d`，target `t_969f10a67b5c`）。
  本轮用 `core_target_open` 打开它后，用 `native_strings_find` 搜名称/设置/消息，
  用 `native_xrefs_list`/`native_function_address_show` 跟引用
  （`__cstring` 模块名字符串有引用，如 `core.blacklist_manager` @0x101cf2034 ←
  `_module_code_core$blacklist_manager`；`constant_bin` 常量串无直接引用，经
  Nuitka 常量表按索引访问），再逐个用 `native_function_pseudocode` 读取并等待全部结果（见下表证据 ID）。
- 常量数值在内层的 Nuitka 常量表（`constant_bin` 段）中：字符串为类型字节+`\0`结尾文本，
  整数为 `l`+无符号 LEB128，字典为`D<计数>`+全部键+全部值。文中数值均按此解码核对，
  不是从界面猜的。标注：observed=直接读到；derived=由常量+伪代码结构推导；estimated=未确认（已尽量清零）。

### 本轮复核（逐个等待完成的反编译，证据 ID 为本轮实际执行）

- 外层重新 `core_target_open`（`t_aac8e9170630`）后，对 `find_source_files` /
  `make_request` / `split_data` / `prepare_payload` / `开始AI重构` / `混淆复杂度` /
  `注入比率` / `控制流平坦化` / `extract_class_names` / `execute_rename` 做
  `native_strings_find`（limit=5）均为 0 条，证据如
  `find_source_files` ev_2da0e38f470f7627b3746faf744674f5448f8c11d240ebc6dce0bc27e84d0cfe、
  `make_request` ev_9affce7de8f374b27db31ddb8e064fdfa576d116c1c940d452d28d841ad0dcbd、
  `split_data` ev_d7c22dd95c72a667c772baf0ddc3820869ad194386c53aec8467aa3be3b339ac。
- 内层重新 `core_target_open`（`t_969f10a67b5c`）后同名搜索均命中 `constant_bin`，
  如 `find_source_files` ev_5b9e9e65705c65ae6d858ba44ddac35c3a457781b00b14423860b89b94552e31
  （10 条，含 `RefactorTaskManager.find_source_files`）、`make_request`
  ev_2c00401be6206461ee9f6dc34ceccc309dd6bdc95d212d49377a080beb1e2a1c、
  `split_data` ev_066650efd77ace8e56d120c62b2115fb40fee231e5381a14b3ccdefbf7c7b6c2、
  `开始AI重构` ev_f38e437f160381b3742e2f870b8660bf7210aeb2663e41527f6a37f54cc440a0、
  `混淆复杂度` ev_980072128b8953ec55a85a40b8a6963ec268736d4514ae2a3e2fbe5ab9a1c50f、
  `注入比率` ev_824119459f11e1e2ad36dd13b116c8d531d6af359d2d4aac8aa08f218299c443。
- 跟引用：`native_functions_search` 由名定位实现函数（如 `make_request` 实现
  ev_388916a60d39a613a036b7c1283cae0199411c897c8924a1b52429bca5937f02 →
  `_impl_...make_request` @0x1004aab44）；`native_function_references_list` 显示其唯一
  入边来自 `_MAKE_FUNCTION_...make_request` @0x100494128
  （ev_e5ebf0eafd7936e14df79bfaa8aa46f111ccdf86d68b87c8e547b2f345a11a16）。
  `__cstring` 的 `core.blacklist_manager` @0x101cf2034 有 1 条字符串引用
  （`_module_code_core$blacklist_manager` @0x100412bf0，
  ev_8d867b9ad5ef1a2cef145a13347cbe25d1b1f7a7a1c9f03a3cd49ad6022483ad）；
  `constant_bin` 常量串引用数为 0（Nuitka 按索引访问常量表），故数值另按常量表解码核对。
- 逐个 `native_function_pseudocode` 并等待全部结果：下表每个地址的证据 ID 与本轮
  执行一致（内容确定性哈希，如 `find_source_files` 包装器 ev_36d47f6a…、生成器主体
  ev_50af5c7a…、`make_request` ev_9fa12405…、`_xor_encrypt` ev_27186b6c…）。
  新增核对：`find_dart_files` 实现 @0x100b5f430（ev_81f4edec5d449b3050a419096aebd89042acd712a45837c7a9dfbadb46aff2f3）
  与生成器主体 @0x100b5f560（ev_3165b70bbdbcb74ddf8b5242d2e6dbbcf5f29cff96671f101915205b8b98817a）；
  `_allocate_chunks` 的 `_MAKE_FUNCTION` @0x100c6c4dc 反汇编
  （ev_d2d619585ab2859716d1bbf347d3a7635148941b537b8289ce5858fad9a2505e）中
  `adrp x0,0x101c71000; add x0,#0x154` 即实现入口 0x101c71154，与伪代码
  ev_c0a4ba09… 的入口一致（内置函数发现因指令上限漏列该实现，Deep 伪代码可达）。
- 本轮（Deep mode）重新执行：先 `core_target_open` 外层主程序
  （`/Users/Zero_D_Saber/Downloads/confution-3.0.0-macos-arm64`，`t_aac8e9170630`），
  对 `find_source_files`/`make_request`/`split_data`/`prepare_payload`/`extract_class_names`/
  `execute_rename`/`_record_failure` 及中文设置/消息串逐个 `native_strings_find`
  均为 0 条（如 ev_2da0e38f…、ev_9affce7d…、ev_2f9f8f32…）；再 `core_target_open`
  内层 `confution-inner.bin`（`t_969f10a67b5c`，SHA-256 `969f10a6…884d`）同名搜索全命中
  `constant_bin`（如 find_source_files 10 条 ev_5b9e9e65…、make_request 5 条 ev_2c00401b…、
  split_data 3 条 ev_066650ef…、`_record_failure` 4 条 ev_5cba3d20…）。
  跟引用：`native_functions_search` 定实现（make_request `_impl_…` @0x1004aab44）、
  `native_function_references_list` 其唯一入边 `_MAKE_FUNCTION_…` @0x100494128
  （ev_e5ebf0ea…），`_record_failure` 两实现入边 ev_e08f5b8d…/ev_205e20b0…，
  `__cstring` 串 `core.blacklist_manager` @0x101cf2034 的引用
  `_module_code_core$blacklist_manager` @0x100412bf0（ev_8d867b9a…，ev_7f73a0bd…）。
  随后逐个 `native_function_pseudocode` 并等待每个结果（下表全部地址，ID 与上表一致），
  并新增两管理器 `__init__`，解出停止阈值 15（finding fnd_8）。

## 已反编译函数（地址 + 本轮伪代码证据）

| 函数 | 地址 | 伪代码证据 |
|---|---|---|
| `managers$refactor_task_manager.find_source_files`（包装器，只建生成器） | `0x100c1c048` | ev_36d47f6ab57e1413ea582ece75d257d30c1a0a660206b84b587794dd1bdf27d3 |
| 同上生成器主体 `...find_source_files_context` | `0x100c1c168` | ev_50af5c7a4798156bd2511c706fb72a9aba49533f1493201a7916e46634d10dbf |
| `managers$refactor_task_manager._analyze_and_chunk_code` | `0x100c2d4ac` | ev_837c53040c2bcf6923688d057232abb3ed4c75348ccacca8bc5c13803a87540f |
| `core$processor_manager.make_request` | `0x1004aab44` | ev_9fa124056ec07ea96487c5592ac02116afafaf62ea5334d5bec101ee831cb378 |
| `core$processor_manager._get_weighted_api` | `0x1004a3f98` | ev_b223d05db55cdd28c89ac82675e5c45dada17ed796678aa2727831b189c5abc6 |
| `core$processor_manager._check_rate_limit` | `0x1004a7ae0` | ev_c6b33173a99abd83e8c745427b144d06522ed77f3d0fed5df7a35a570eb503e1 |
| `core$processor_manager._create_session` | `0x10049f44c` | ev_8723f5684714ab63c00aa5895efe8a7c45c95fca87db61f8a238b1248cab5696 |
| `processors$code_processor._process_chunk_with_api_tracked` | `0x100e405f4` | ev_f1a34ba9fa8abeb4ef6cc6cb9fc449cc21af6f46ecc3124bffde1291646385ec |
| `managers$flutter_refactor_task_manager._call_api_for_dart` | `0x100b74448` | ev_eddcf430b127c6232d14ac9bfaa2eb979964171e350bd04fa12bb5b2f29e1fe1 |
| `managers$flutter_refactor_task_manager._split_code` | `0x100b71840` | ev_c4d821cd58c9cf43cb34c205aadf9d7479d6d55801e918496bacc56d7db5fb48 |
| `core$steganography$steganography_core.prepare_payload` | `0x1004b7cb4` | ev_e5c8db92773fe0cd5cf4e148e7b2cb0cf39e072c74156d141814d73390668ebc |
| `core$steganography$steganography_core.split_data` | `0x1004b9528` | ev_1d0a16da88ae57804e3aaf5940a1e673440e7ad5f9ded21aa1b8f4491d63b0e1 |
| `core$steganography$steganography_core._xor_encrypt` | `0x1004c274c` | ev_27186b6c478a62ec3eee9833c63b00b24a665f4775a3678b3391bc74a393b028 |
| `core$steganography$steganography_core.create_carrier_payload` | `0x1004ba560` | ev_99f6de724d942565ec169c439324942a9af730e327eba752949b5d6fcc307028 |
| `core$steganography$steganography_core.embed_to_file` | `0x1004bc26c` | ev_7db7446a9f30b3503eeca3c4fc355c6778e68cec7cc4bd49a0cfdfd38ccbde08 |
| `managers$steganography_manager.scan_carriers` | `0x100c71038` | ev_c3c8f97b26f0664ec10dc66c352b4240ceb5cb5d980575037c796c0999d0b5b3 |
| `managers$steganography_manager._allocate_chunks` | `0x101c71154` | ev_c0a4ba0946fe44790ca5848b3f683c76397567cea81a9add163a485f0c798c99 |
| `managers$steganography_manager._generate_loader` | `0x100c82578` | ev_8baa046e12edd703e3817ca5a814d1b0efc674062733e4e15cd056113e04e84e |
| `managers$swift_obfuscator_manager.extract_class_names` | `0x100ca6730` | ev_6daaf44aef3e37805de812e15822a7c2ddff31c818814d56c11847e4fcb11018 |
| `managers$safe_method_obfuscator_manager._safe_replace_method` | `0x100c5ac30` | ev_192e86b09d8ae85ef408d5adaf51c801be4c2d5b36e5b3d4f5390fe19c0c99b0 |
| `managers$pod_rename_manager.execute_rename` | `0x100bff014` | ev_790ab5fc1636953f82d867ec5c670c8752449dfb4177cad4a4506d1f1091889f |
| `ui$tabs$pod_rename_tab.auto_generate_names` | `0x10181af18` | ev_302de78b8ada4b4f4279b261f39b176020c08ca8a4e7a5c968ad29f755a051d1 |
| `core$injection_strategies$base_strategy.__init__` | `0x100443498` | ev_b425e23c682a9ffb8b9404644794dff8eacba54702637840e8a3498f6d4e2d01 |
| `core$app_config_manager.get_refactor_config` 群 | `0x1003e2a60` 起 | ev_abaca7cd1f1a4945126e2a672f4a9fb8299e5e3ea8e785910d6495157b35e0b8 |
| `core$app_config_manager.load_refactor_config` | `0x1003fa1c8` | ev_e73335d0f827909259332789322027495853e2e66a967e25cebb8ec5088dc61f |
| `core$app_config_manager._validate_and_merge_refactor_config` | `0x1003fd824` | ev_db37b81dd7e79924a9b44910b243e87376700360f48d5be4e9856c3a98b1ed1a |
| `core$app_config_manager.get_ai_refactor_config` | `0x1003dfee0` | ev_4b82f7bd43fba49155e691dccfc47f65ff0ae68589ff9462e9edee0c6195bd5a |
| `managers$flutter_refactor_task_manager.find_dart_files`（包装器） | `0x100b5f430` | ev_81f4edec5d449b3050a419096aebd89042acd712a45837c7a9dfbadb46aff2f3 |
| 同上生成器主体 `...find_dart_files_context` | `0x100b5f560` | ev_3165b70bbdbcb74ddf8b5242d2e6dbbcf5f29cff96671f101915205b8b98817a |
| `managers$refactor_task_manager._record_failure` | `0x100c18dd4` | ev_ef8ce8e96fb5a18b273d31b20c3a155a584fdf0753b3ee07521756a4459ad51b |
| `managers$flutter_refactor_task_manager._record_failure` | `0x100b7cc10` | ev_8f94c5a30754fc70a2c9f2a0ec840e2c31b0eda3fa7cc5352f63167d28b79c9e |
| `managers$refactor_task_manager.__init__`（`max_consecutive_failures`赋值） | `0x100c0d654` | ev_1d93a6a00a2e02f151f5c2cc98339e494be6bb634866a17f00e3bc3e8d213b85 |
| `managers$flutter_refactor_task_manager.__init__`（同上） | `0x100b5d384` | ev_db2f27906b29204eaecd0716117e4bcc0b818f337bd1e19f961a42124cfdd9d9 |

关键字符串搜索证据（`native_strings_find`，内层）：`find_source_files`
ev_c07c81440bc673c54e17cc18c42128bf765427bbda67bcdd359b12c6205dcb43；`make_request`
ev_f49279cdcb30c4471e93b98832615457b450b4bc94012f19b3802daa5c65f042；`split_data`
ev_78b4333aeaaace2fb7002a74317931571e07ca7031d43f48bb1342d073b5d6c4；
`开始AI重构` ev_a3d7ed82bf675ed8aeea7411048b32a5d26bb36465196ef1de5894fe388dd508；
`/build/`（黑名单规则）ev_ff5dd347be4ba53e9f600dc515e7ecc576a75be330d98e471a96d44a5463f9dd；
`混淆复杂度` ev_ab62cd815b47452f10104beb97f3d8a71e5c7337a7cafeb1d933df463e1b7831；
`注入比率` ev_70be39069b1d620726886c33752f1760370530390c86ac4638f0583547fddf74；
`控制流平坦化` ev_22009212ba66b3d621ea4f8f8021a2d4353d9f21ea04a2f83ba7df6965840c0c。

## 扫描规则（find_source_files @0x100c1c048 / 主体 @0x100c1c168）

- observed：`os.walk(directory)` 递归；文件被保留当且仅当
  `filename.endswith((".m", ".mm", ".swift"))`（常量元组 `T\x03 .m .mm .swift`），
  且 `blacklist_manager.is_file_blacklisted(relpath)` 为假；日志输出
  `已过滤黑名单文件: {filtered_count}`、`共过滤 {n} 个黑名单文件`。
  没有按目录名排除（不排除 Pods/build），没有文件数/大小上限常量：
  常量表里不存在 20000（`l\xa0\x9c\x01`）、10485760（`l\x80\x80\x80\x05`）；
  仅有的 200000 是 tiktoken 词表 id（`<|reserved_200000|>`），与扫描无关。
  上一版写进程序的「最多 20,000 文件 / 单文件 10 MiB / 200,000 条目 / 64 MiB 总量」
  是上一轮的发明，本轮已从构建中删除。
- derived：`os.walk` 默认 `followlinks=False`，符号链接目录不跟随。
- 连续失败追踪（`_record_failure` refactor @0x100c18dd4
  ev_ef8ce8e96fb5a18b273d31b20c3a155a584fdf0753b3ee07521756a4459ad51b、
  flutter @0x100b7cc10 ev_8f94c5a30754fc70a2c9f2a0ec840e2c31b0eda3fa7cc5352f63167d28b79c9e，
  入边分别来自 `_MAKE_FUNCTION` @0x100c0ccdc/@0x100b5cfe4）：
  警告阈值 5 个文件（`l\x05` @0x10238b73f refactor / @0x1023838b0 flutter，
  紧邻警告文案 `⚠️ 已连续 … 个文件处理失败，继续失败将自动停止任务`），
  自动停止触发值 **`max_consecutive_failures` = 15**：两管理器 `__init__`
  （refactor @0x100c0d654 ev_1d93a6a00a2e02f151f5c2cc98339e494be6bb634866a17f00e3bc3e8d213b85、
  flutter @0x100b5d384 ev_db2f27906b29204eaecd0716117e4bcc0b818f337bd1e19f961a42124cfdd9d9）
  的属性赋值簇 `…_consecutive_failures_lock, l\x0f, a_max_consecutive_failures,
  _failure_stop_reason…` 中 `l\x0f`（15）是唯一非单例整数常量
  （refactor @0x10238af7f、flutter @0x102382740；串证据 ev_d18e833d…），
  即 `self.max_consecutive_failures = 15`；计数达该值时 `_record_failure`
  置停止标记并打 `🚨 连续 {n} 个文件处理失败…🛑 自动停止任务`。
  构建原估计值 10 已改为 15（`ConfutionConstants.consecutiveFailureStop`）。
  标 derived（常量簇唯一整数 + 伪代码赋值结构，Deep 伪代码不把常量表整数展开为字面量）。

### 黑名单默认规则（BlacklistManager，`core.blacklist_manager`）

observed，默认 8 条（`L\x08` 后依次为）：

1. `.*\.test\.(m|h|swift|mm)$`（注意是 `.*\.test\.`，上一版的 `.*/test\.` 是错的）
2. `.*/build/.*`
3. `.*/DerivedData/.*`
4. `.*/AMDebugTool/.*`
5. `.*/TLPhotoPicker/.*`
6. `.*/MMNetwork/.*`
7. `.*/LMBetaModule/.*`
8. `.*/LMLogModule/.*`

`is_file_blacklisted` 用编译后的正则对路径匹配（`_get_compiled_patterns`）。
设置页「快速添加」四项：测试文件（规则1）、Pods目录 `.*/Pods/.*`、
构建目录 `.*/build/.*`、DerivedData `.*/DerivedData/.*`。

## AI 请求（make_request @0x1004aab44；重试在调用方，不在 make_request 内）

- observed：`make_request(self, config, payload)` 本身无重试循环、无退避变量；
  它走 `get_session`→`session.post(api_url, json=payload, timeout=…)`，
  超时默认 300 秒（`l\xac\x02`，`get_session` 常量组）。
- observed，重试在两个调用方（完全相同的模式）：
  - `processors$code_processor._process_chunk_with_api_tracked` @0x100e405f4
  - `managers$flutter_refactor_task_manager._call_api_for_dart` @0x100b74448
  局部变量含 `max_retries, base_delay, attempt, delay`；常量组含
  `base_delay = 2`（`l\x02`，单位秒）、尝试计数上限相关 `l\x03`（3 次尝试，见下）、
  成功状态 `200`（`l\xc8\x01`）、限流状态 `429`（`l\xad\x03`，仅 Flutter 版显式处理）。
  失败日志：`❌ API '{name}' 请求失败 (尝试 {n}/3): {status}…` /
  `🔄 等待 {delay} 秒后重试...` / `💥 API '{name}' 处理失败，所有 {3} 次尝试均失败`；
  Flutter 版在 429 时文案为 `API 限流，等待 {delay} 秒后重试...`，Timeout 时
  `API 请求超时 (尝试 {n})`。上一版「最多 3 次、退避 1 秒/2 秒、归因于 make_request」
  已更正为：3 次尝试，`base_delay=2s`，等待随尝试递增（首次 2s、其次 4s；
  3 次尝试下两种常见公式 `base*2**attempt` 与 `base*(attempt+1)` 给出相同序列，
  精确公式标 derived）。
- observed，负载均衡（`core$processor_manager`，`config/code_processor_config.json`
  默认 `load_balance_strategy="权重轮询"`、`api_configs=[]`）：
  - `get_optimal_api`：策略 `"随机选择"`→`random.choice(enabled_configs)`；
    否则（默认权重轮询）→`_get_weighted_api` @0x1004a3f98。
  - `_get_weighted_api`（derived 公式）：维护 `api_usage_weights[name]={weight,current}`，
    `usage_ratio = current/weight`，选 `usage_ratio` 最小者，选中后 `current+=1`。
    `min_usage` 在局部变量中出现（`Z\x04` 标记）。
  - `_check_rate_limit` @0x1004a7ae0（observed）：每 API 一个 `deque` 时间戳历史；
    `rate_limit = config.get("rate_limit", 60)`（`l<`=60），窗口
    `timedelta(minutes=1)`；历史满时返回
    `await_seconds=(oldest+60s-now).total_seconds()`，调用方
    `time.sleep(await_seconds)` 并打日志 `⏳ API '{name}' 频率限制: 等待 {await_seconds:.1f} 秒`。
  - `_create_session` @0x10049f44c（observed/derived）：并发数
    `c = clamp(config.get("concurrent_limit",1), 1, 30)`（常量 1、30、`min`、`max` 均在常量组），
    `HTTPAdapter(pool_connections=c, pool_maxsize=c, max_retries=Retry(amount=2))`
    （`amount` 旁常量 `l\x02`），会话挂 `http://`/`https://` 适配器，`proxies=None`。
  - `_setup_headers`（observed）：恒设 `Content-Type: application/json`；
    `provider=="Google Gemini"` 时用 `X-goog-api-key: {api_key}`，否则
    `Authorization: Bearer {api_key}`。

### API 配置对话框默认值（`ui.dialogs.api_config_dialog`，上一版的 estimated 已替换）

展示名称说明：本节及 mechanics.json 的原版专用服务名称已按用户要求匿名化为“OpenAI 兼容”；原版地址仅作为调查事实记录。当前应用的新增配置使用通用自定义服务及示例地址，迁移已有配置时保留其实际连接信息，不能把此展示命名当成原始二进制文字。

observed，13 字段字典默认（键顺序）：`name="", provider="OpenAI 兼容", api_key="",`
`api_url="https://ark.cn-beijing.volces.com/api/v3/chat/completions", model="",`
`multimodal=False, max_input_tokens=30000, max_output_tokens=32000, enabled=True,`
`weight=1, concurrent_limit=1, rate_limit=1, timeout=300`。
（`l\xb0\xea\x01`=30000，`l\x80\xfa\x01`=32000，`l\xac\x02`=300；`p` 为「重复上一常量」标记，
故 concurrent/rate 与 weight 同值 1。此处 dialog 默认与 `_check_rate_limit` 的缺键回退 60 并存：
dialog 总会写出 rate_limit 键，缺键时才用 60。）
observed，服务商下拉只有四项：`Google Gemini | OpenAI 兼容 | OpenAI | Other`；
切换服务商时填充的默认 URL：OpenAI 兼容→`https://ark.cn-beijing.volces.com/api/v3/chat/completions`、
OpenAI→`https://api.openai.com/v1/chat/completions`、
Gemini→`https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-pro:generateContent`；
模型输入占位：OpenAI 兼容 `例如: ep-20241203140648-xxxxx`、OpenAI `例如: gpt-4`、
Gemini `例如: gemini-2.5-pro`。spinbox：`max_input_tokens` 最小 1000、最大 200000000；
`max_output_tokens` 最大 100000000；`weight` 1–10；并发提示 `单个API的最大并发请求数，建议1-3`。
observed，请求体（`_call_api_for_dart` / `_build_request_payload_for_config`）：
`temperature=0.3`（双精度常量 `f333333\xd3?`），`max_tokens/maxOutputTokens=8192`（`l\x80@`）；
Gemini 体为 `{"contents":[{"parts":[{"text":prompt}]}],"generationConfig":{"temperature":0.3,"maxOutputTokens":8192}}`，
其余服务商为 OpenAI 兼容体 `{"model":config.get("model","gpt-4"),"messages":[…],"temperature":0.3,"max_tokens":8192}`；
Gemini 响应取 `candidates[0].content.parts[0].text`，其余取 `choices[0].message.content`。
本机 GGUF/MLX/Ollama/LM Studio 不是原版服务商（上一版的扩充保留在我们的 UI 中，
MECHANICS 标为本机扩展，不冒充原版）。

### 配置默认值（`core$app_config_manager`，常量表解码）

- observed，`default_config`（`config/app_config.json`）：
  `{"project_path":"","source_path":"","theme":"dark","last_updated":null}`。
- observed，`default_ai_config`（`config/ai_refactor_config.json`）：
  `{"target_directory":"","code_switch":{"use_main_dir":true,"custom_directory":""},"unprotected_symbol_dirs":[],"last_updated":null}`。
- observed，`default_git_config`（`config/git_config.json`）：
  `{"git_base_commit":"","git_start_index":0,"git_end_index":0,"custom_ignore_patterns":[],"last_updated":null}`
  （两索引 0 与增量页两个 spinbox 的 UI 默认 0 一致）。
- observed，`default_swift_config`（`config/swift_obfuscator_config.json`）：
  `{"project_dir":"","output_classes_path":"","output_mapping_path":"","excluded_names":[],`
  `"class_prefix":"MC","min_class_name_length":7,"naming_strategy":"mixed","last_updated":null}`。
- observed，`default_pod_config`（`config/pod_rename_config.json`）：
  `{"pod_map":{},"pods_roots":[],"project_dir":"","podfile_path":"","last_updated":null}`。
- observed，`default_method_config`（`config/method_obfuscator_config.json`）：
  `{"project_dir":"","func_list_path":"","output_mapping_path":"","method_prefix":"method",`
  `"source_extensions":[".m",".h",".mm",".pch"],"filter_prefixes":[],"regex_excludes":"","last_updated":null}`。
- observed，`default_git_refactor_config`（`config/git_refactor_config.json`，11 键）：
  `history_file="log/git_changes_history.json", max_workers=4, log_level="INFO",`
  `log_file="log/git_refactor.log", backup_enabled=true, auto_save_interval=5, pod_prefix_path="",`
  `backup_suffixes=[".bak"], ignore_patterns=[17 项，见下],`
  `file_extensions=[".m",".mm",".swift"], last_updated=null`；
  ignore_patterns 17 项依次：`Pods/ Carthage/ Build/ DerivedData/ .git/ node_modules/`
  `*.xcworkspace *.xcodeproj .DS_Store Source/CMAudioRoomBusiness Source/CMAudioRoomSDK`
  `Source/AMDebugTool Source/MMNetwork Source/LMApplePayment Source/LMBetaModule/LMBetaModule`
  `Amar/AppDelegate.m Source/LMDataModule`。
- observed，`default_refactor_config`（`config/refactor_task_config.json`）：
  `{"processors":[4 项],"last_updated":null}`，每项
  `{"name":<comment|sensitive|code|compilation>,"enabled":true,"config":{}}`。
- observed，`default_flutter_config`（`config/flutter_refactor_config.json`）：
  同 ai_config 外加 `"enable_dart_analyze":true, "max_input_tokens":50000`（`l\xd0\x86\x03`）。
  代码块分割总开关即此 50000：`config.get("max_input_tokens", 50000)`，
  以 `calculate_token_length`（`utils.tokenizer`，tiktoken `o200k_base` 编码）判长，
  超限才按函数边界切分。

## Flutter（_split_code @0x100b71840；find_dart_files）

- observed：`find_dart_files` 用 `os.walk`，跳过模块级 `SKIP_DIRS`（15 项集合）：
  `ios .pub build android .idea linux test .pub-cache .git macos .vscode integration_test windows .dart_tool web`；
  保留 `*.dart` 且未被黑名单过滤掉的文件——本轮按常量表复核更正措辞：该函数上下文
  紧随其后即有 `ablacklist_manager` @0x1023828ba、`ais_file_blacklisted` @0x1023828cd、
  `afiltered_count` 与日志 `u已过滤黑名单文件: ` @0x1023828f8，即 Dart 扫描同样经
  `blacklist_manager.is_file_blacklisted(relpath)` 过滤（`use_blacklist=true`）；
  伪代码 ev_3165b70b…。上一版构建把 Flutter 与 ObjC/Swift 混扫，
  本轮改为独立的 Dart 模式扫描。
- observed：`_should_skip_file` 跳过 `*.g.dart`、`*.freezed.dart`、内容以 `part of` 开头、
  以及首个非空行以 `//`/`import`/`export`/`part` 开头的文件。
- observed：`DartParser.split_code`（`parsers.dart_parser`）用正则
  `((?:@\w+(?:\([^)]*\))?\s*)*(?:abstract\s+)?(?:class|mixin|extension)\s+\w+[^{]*\{)`
  找声明起始点，在边界处切分代码块；失败时日志 `分割代码失败: {e}`。
- observed：建议复杂度类工具文案之外的并发：`get_concurrent_status` 的
  `amax_allowed_concurrent` 决定文件级并发数（`🚀 文件级并发模式: 同时处理 {n} 个文件`）。

## Swift 类名（extract_class_names @0x100ca6730）

- observed：`find_swift_files` = walk + `endswith(".swift")`。
  `extract_class_names(file)` 没有正则兜底：运行外部命令
  `sourcekitten structure --file {path}`（`capture_output, text, check`），
  `json.loads(stdout)` 后 `_process_structure` 递归：
  节点 `key.kind` ∈ {`source.lang.swift.decl.class`, `source.lang.swift.decl.struct`} 时取
  `key.name`，保留条件 `len(name) >= min_class_name_length`（配置默认 7）且
  `not name.isupper()`，递归进入 `key.substructure`。出错时只打
  `处理文件 {file} 时出错: {e}` 并跳过该文件。当前构建同样要求 SourceKitten，
  无该命令时明确提示并返回空结果，已删除早期正则兜底。
- observed：`_is_system_class`（生成映射时排除）：前缀表 45 项
  （UI NS CG CF CA AV CM CV WK JS SK SCN MK CL PK SK GK MTL MTK AR RK HK HM CK CD NK VN NL ML CN EK MP PH AS AU
  Swift Dispatch Combine OSLog os_ Foundation Core Darwin Objective ObjC）。前缀长度>2立即排除；
  长度<=2还需余部首字符大写，且名称含View/Controller等系统类型词（@0x100cab610）。
  与精确名表 44 项（State SDWebImage … Codable，含 State/Set/Int/String/Float/Double/Bool/Error/View/App 等）。
- 当前核正为七策略：iOS标准、iOS描述、专业技术、MVVM、创意、混合、简洁。
  八词表、组合和回退链详见 RENAME-EVIDENCE.md。早期“三选项”及混合随机抽2~3词的
  描述已被此次解码否定；2~3仅为旧组合回退参数，不能代表实际混合策略。
  混合权重为35/25/15/15/7/3；25% MVVM分支缺参而进入ASCII回退为ARM推导，未做原版运行证明。

## OC 方法（_safe_replace_method @0x100c5ac30；MethodObfuscatorManager）

- observed：扫描正则三式（`managers$method_obfuscator_manager` 常量）：
  方法式 `[-+]\s*\([^)]+\)\s*(\w+)(?::\s*\([^)]+\)\s*(\w+))?`、
  `@selector` 式 `@selector\s*\(\s*(\w+)(?::\s*(\w+))?\s*\)`、
  `performSelector` 式 `performSelector\s*:\s*@selector\s*\(\s*(\w+)(?::\s*(\w+))?\s*\)`。
  取第一个捕获组为方法名（多段选择子第二组仅用于整名替换的安全性判断）。
- observed：`generate_safe_mapping` 在替换前排除属性 getter/setter 配对
  （`_detect_setter_getter_pairs`）、IBOutlet/IBAction 名
  （`analyze_ib_outlets` / `_extract_objc_ib_outlets` / `_extract_swift_ib_outlets`）；
  `_safe_replace_method(content, original, obfuscated, file_path)` 做边界安全替换后返回新文本；
  `rollback_from_mapping` 以映射表反向替换回滚。UI 自动扫描默认过滤前缀文本为
  `init\nset\nget\ntest\n_`（`AutoScanDialog` 常量组）。
- derived：上一版构建用 `^\s*[-+]…` 锚定行首，本轮改用原版三式（无行首锚）。

## Pod 改名（execute_rename @0x100bff014；auto_generate_names @0x10181af18）

- observed：`execute_rename(self, pod_map, pods_roots, project_dir, podfile_path, local_pods)`：
  逐个本地 Pod 先 `rename_local_pod_source`（替换路径旧名片段；路径不变时改为同级新名，
  已安装 `Pods/<旧名>` 另行移动到 `Pods/<新名>`，含 `_rename_subdirectories`、
  `_rename_source_files` 按源文件扩展名改文件名）、`update_podfile_paths` 改 Podfile 的
  `:path => '…'`（正则 `(:path\s*=>\s*['"][^'"]*?)([^'"]*?['"])`），
  再 `replace_in_podfile`（`pod\s+['"]` / `pod_local\s+['"]`，`def … end` 块用
  `(def\s+\w+.*?end)`+DOTALL 特殊处理，`#[^\n]*` 注释不动）、
  `replace_in_podspec_dependencies`（`dependency\s+['"]` 以及
  `prefix_header_contents\s*=\s*['"](.*?)['"]`）、`process_pch_file`、`replace_swift_binding_macros`
  （检测到 Swift 绑定文件时特殊处理）、`replace_in_file` 全项目替换；
  替换项目时跳过目录 `{.git, Pods, .svn, Carthage}`、跳过 `.framework/.xcframework/.bundle` 后缀；
  失败时收集 `error_msg/traceback`。`execute_rollback` 做反向操作。
- observed：「智能生成名称」弹窗（`ui$tabs$pod_rename_tab`）只有三种策略：
  添加前缀（占位 `例如: MC`）、添加后缀（占位 `例如: Module`）、替换部分字符
  （查找占位 `例如: LM`、替换为自由输入）；新名 = 对原名做该操作，不是从词库另造名字。
  上一版构建的 Aurora/Beacon 等随机词表已删除，改为前缀策略（默认前缀示例值 MC）。
- observed：Podfile 扫描（`PodScanWorker._parse_podfile`）支持 Ruby 变量
  `^([A-Z][A-Za-z0-9_]*)\s*=\s*['"]([^'"]+)['"]` 与自定义函数
  `pod\s+\w+\[?\w*\]?\s*,\s*:path\s*=>\s*([A-Z][A-Za-z0-9_]*)\s*\+` 等解析。

## 代码注入（base_strategy.__init__ @0x100443498；`ui.tabs.code_injector_tab`）

- observed：`ComplexityLevel` 1–5，`__init__(complexity, seed)` 文档
  `complexity: 复杂度级别 1-5 / seed: 随机种子（用于可重复的测试）`；
  UI tooltip 五档语义：`1 - 最简单：单语句闭包 / 2 - 简单：带条件分支 /`
  `3 - 中等：带循环和集合操作 / 4 - 高级：内存操作和屏障 / 5 - 专家：原子操作和复杂计算`。
- observed，UI 默认（常量组）：比率滑杆 `setMinimum(0) setMaximum(100) setValue(30)`
  → 默认注入比率 30%；复杂度 spinbox `1..5` 默认 3；位置下拉 5 项
  `方法开始|方法中间|方法结束|随机位置|多个位置` 默认index 0（方法开始），
  英文枚举映射 `{方法开始:start, 方法中间:middle, 方法结束:end, 随机位置:random, 多个位置:multiple}`。
  上一版的 `分支内部/循环内部` 是发明选项，本轮已删。
- observed：高级选项三项——注入死代码（不透明谓词）、控制流平坦化（文案
  `控制流平坦化（复杂度≥4生效）`：≥4 才生效，上一版此项正确，保留）、
  随机化生成（禁用时用固定种子、结果可重复）。
- observed：默认方法过滤正则 8 条（注入页文本框初始内容，逐行）：
  `^preferred.*Instance$ ^reuse.*Identifier$ ^description$ ^debugDescription$ ^hash$`
  `^isEqual.* ^copy.* ^mutableCopy.*`；空行与 `#` 开头行忽略。
- observed：注入文件类型勾选为 Objective-C (`.m, .mm`)（预览对话框文案
  `Source Files (*.m *.mm *.swift)` 是预览选择，注入主体处理 .m/.mm）；
  帮助文案：不透明谓词用数学恒等式、控制流平坦化转 switch-case、花括号包裹每个 case
  以避免 C99/C11 变量声明跳转问题、volatile/内存屏障防优化——这些是策略模块 docstring，保留在参数表。

## 数据隐写（prepare_payload @0x1004b7cb4 … _allocate_chunks @0x101c71154）

- observed，`SteganographyConfig` 默认：`version="1.0.0"`, `chunk_size=65536`（`l\x80\x80\x04`）；
  `ChunkInfo` 字段 `chunk_id, carrier_path, carrier_type, offset, size, checksum`；
  `CarrierType` 枚举值 `png=PNG svga=SVGA jpg=JPG webp=WEBP binary=BINARY`。
- observed，`prepare_payload(self, source_path)`（docstring「准备数据：读取 -> 压缩 -> 加密」，
  返回 `(处理后数据, 源文件哈希, 原始大小)`）：读文件 → `hashlib.sha256(raw).hexdigest()` →
  `zlib.compress(data, level=6)`（常量组 `acompress azlib T\x01 l\x06 T\x01 alevel`）→
  `_xor_encrypt(compressed, key)`；密钥为空时在管理器层
  `secrets.token_hex(16)` 自动生成（`l\x10`=16 字节→32 位十六进制字符）。
- observed，`_xor_encrypt(self, data, key)`：
  `key_bytes = key.encode('utf-8'); key_len = len(key_bytes);`
  `return bytes(b ^ key_bytes[i % key_len] for i, b in enumerate(data))`
  （自带 `<genexpr>` 子函数，docstring「XOR加密/解密」）。上一版写死的单字节键 `0x5A`
  是发明，已删除。
- observed，`split_data(self, data, chunk_size)`（docstring「简单分片，不打乱顺序」）：
  `return [(chunk_id, data[chunk_id*chunk_size:(chunk_id+1)*chunk_size]) …]`，
  即按 `range(0, len(data), chunk_size)` 切片并配序号（伪代码返回相关列表，元组长度 2）。
- observed，嵌入格式（类 docstring 与 `create_carrier_payload` 常量组一致），追加到载体文件末尾：
  `[STEG_MARKER 8字节] + [总分片数 4字节 big-endian] + [本载体分片数 2字节] +`
  `[(分片ID 4字节 + 长度 4字节 + 数据) * n] + [CRC32 4字节]`；
  `STEG_MARKER = b"\xde\xad\xbe\xefSTEG"`（常量组 `c\xde\xad\xbe\xefSTEG`）；
  打包用 `struct.pack(">I", total)`、`struct.pack(">H", count)`、`struct.pack(">I", chunk_id)`、
  `struct.pack(">I", len(chunk_data))`，CRC 为 `crc32(payload) & 0xFFFFFFFF` 后 `>I` 打包；
  `embed_to_file` 以 `wb` 写 `original + carrier_payload`（追加），并先 `rfind` 检测旧标记位置。
  上一版的页脚文本 `\nCFSTEGO1:{i}:{n}\n` 与等分分片是发明，已删除。
- observed，提取：`extract_from_data` 按 `>I`/`>H` 解头、`ID+LEN` 循环读分片，
  缺片时报错 `缺少分片: {id}`；`reassemble_and_decrypt` 按 id 排序→拼接→XOR 解密→
  `zlib.decompress`（失败文案 `解压失败: {e}`）。清单 `generate_manifest` 写
  `{"magic":"STEG_V2","created":datetime.now().isoformat(),"compressed":…,"encrypted":…,"carriers":[…]}`，
  `json.dumps(indent=2)`。
- observed/derived，`_allocate_chunks(self, chunks, carrier_paths)` @0x101c71154：
  局部变量元组 `T\t` @0x10239545b 为
  `self, chunks, carrier_paths, allocation, carrier_list, chunk_id, chunk_data, carrier_idx, carrier_path`；
  docstring 常量 `u均匀分配分片到载体` @0x1023900c6，伪代码 ev_c0a4ba09… 中含
  `_BINARY_OPERATION_MOD_OBJECT_OBJECT_LONG`（MOD 运算）——即按 `carrier_idx % len(carrier_list)`
  轮询均匀分配到 `allocation[carrier_path]`，不是装满第一个载体。构建实现
  `allocation[idx % chosen.len()]` 与此一致（原「未定版」条目已结清）。
- observed，载体扫描有两层：
  管理器层 `scan_carriers` @0x100c71038 只收 `SAFE_EXTENSIONS`
  `{.json,.dat,.mp3,.bin,.plist,.lottie,.mp4,.svga}`（类属性集合 `S\x08`），
  跳过路径含 `.xcassets`/`Assets.xcassets` 的文件，按大小排序（`sort(key=…, reverse=…)`）；
  UI 层 `SteganographyScanWorker.run` 递归扫描并分级：支持扩展 13 项
  `.json .svga .plist .mp4 .mp3 .png .jpg .jpeg .webp .gif .lottie .dat .bin`
  （类型名 JSON/SVGA/…/BIN），安全字典文案
  `high=安全：不会被iOS处理，推荐使用 / medium=中等：可能被处理，需谨慎 /`
  `low=风险：会被打包处理，隐写数据可能丢失`，其中 `(".png",".jpg",".jpeg")` 明确判为 low、
  `in_xcassets` 为真时也判 low；排序键 `safety_order={high:0,medium:1,low:2}`；
  载体信息字段 `ext, upper, size, capacity, safety, safety_tip, recommended(=high)`。
  「仅安全」按钮文案逻辑为只选 high 且不在 xcassets 中的载体。上一版构建接受
  png/jpg/svg/gif/webp 且不排 xcassets，本轮已按上表改正（capacity 以文件大小计，
  UI「总容量」即选中载体大小之和——常量组中未见容量比例常量，标 derived）。
- observed，UI 分片大小下拉 5 项 `2 KB (2048) | 4 KB (4096) | 8 KB (8192) | 16 KB (16384) | 32 KB (32768)`，
  `setCurrentIndex(1)`→默认 4096；`version_edit` 默认文本 `1.0.0`；
  「压缩数据（推荐）」「加密数据（推荐）」为带说明的勾选项，tooltip 分别为
  `压缩可以减小数据大小，需要更少的载体`、`使用XOR加密保护数据`。

## 界面与日志（参考图 + 常量组中确认的部分）

- 窗口标题 `Confution - Modern Code Refactoring Tool`，深色主题、强调蓝约 `#1E6FF2`（参考截图取色，保留）。
- 左侧导航与全量五页签文案与参考图一致（上一版正确，保留）。
- 「跳过前 N 个文件」默认 0（`skip_files_*` 常量 + 参考图）。
- 日志：上一版的「保留最近 200 条」在原版常量中无依据（无 `setMaximumBlockCount`），
  本轮构建已移除该上限（原版 QTextEdit 为不设上限追加）。这条更正标 observed（缺失证据）。
- 启动日志原文（参考图采集证据）：`✅ 已加载OC混淆默认方法名过滤规则`、
  `✅ 缓存信息已刷新`、`OC混淆配置已从文件加载`——保留。

## 本轮未确认（unknown，不再写进构建冒充原版）

- （已结清）`_allocate_chunks`：均匀（轮询）分配，依据 docstring @0x1023900c6 + 伪代码 MOD 运算，见数据隐写节。
- （已结清）`_record_failure` 自动停止阈值 = `max_consecutive_failures` = 15
  （`__init__` 常量 `l\x0f` @0x10238af7f/@0x102382740，见扫描规则节），不再是估计值 10。
- 载体 `capacity` 是否为文件大小本身（未见比例常量，构建按大小计并标注 derived）。
- 非推理：`_get_weighted_api` 中 `usage_ratio` 的精确表达式标 derived（`current/weight`）。
- 本机 GGUF/MLX/Ollama/LM Studio 是本构建的扩展能力（原版服务商仅四项，见上），
  界面保留但不在 MECHANICS 中冒充原版参数。

## 本机 ACP 代理（本构建扩展，非原版参数；按 ACP 协议实现并实测）

按使用者追加要求实现：像 Zed / Craft Anything 一样，不在本应用里登录或填
API Key，直接驱动本机已安装、支持 Agent Client Protocol (ACP) 的智能体子进程。

- observed（本机实测 opencode 2.2.7）：传输为 stdio 上换行分隔的 JSON-RPC 2.0，
  请求格式 `{"jsonrpc":"2.0","id":N,"method":...,"params":...}`，一行一条。
- observed：`initialize`（本客户端发）params 为
  `{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":true,"writeTextFile":true},"terminal":false},"clientInfo":{"name":"Confution","version":"3.0.0"}}`；
  OpenCode 响应 `result.agentInfo={"name":"OpenCode","version":"2.2.7"}`、
  `result.protocolVersion=1`、`result.authMethods=[{"id":"opencode-login","name":"Login with opencode",...}]`。
- observed：`session/new` params `{"cwd":<会话目录>,"mcpServers":[]}`，响应
  `result.sessionId` 与 `result.configOptions[]`（`category="model"` 时含
  `currentValue` 与 `options[].value`）；新版代理也可能在 `result.models.availableModels[].modelId`。
- observed：`session/prompt` params `{"sessionId":...,"prompt":[{"type":"text","text":...}]}`；
  流式通知 `session/update` 的 `params.update.sessionUpdate` 取值已实测包括
  `agent_message_chunk`（`update.content={"type":"text","text":"收到"}`）、
  `available_commands_update`、`usage_update`；完成响应 `result.stopReason="end_turn"`。
  本客户端另处理 `agent_thought_chunk`、`tool_call`、`tool_call_update`、`plan`（协议同类通知）。
- observed（客户端→代理通知）：`session/cancel` params `{"sessionId":...}` 用于停止生成。
- derived（ACP 通用方法，代码按协议实现，未在本机对 absent 适配器实测）：
  `authenticate` params `{"methodId":...}`（登录由代理自己处理）；
  切换模型先发 `session/set_config_option` `{"sessionId","configId":"model","value"}`，
  失败回退 `session/set_model` `{"sessionId","modelId"}`。
- observed（客户端回代理的请求）：`fs/read_text_file`（可选 `line` 1 起/`limit` 行切片）、
  `fs/write_text_file`、`session/request_permission`。权限响应结果为
  `{"outcome":{"outcome":"selected","optionId":...}}` 或 `{"outcome":{"outcome":"cancelled"}}`；
  不支持的方法答 JSON-RPC 错误 `-32601`，越界/拒绝答 `-32000`。
- observed（本机发现结果，2026-12-09 实测）：`opencode` 2.2.7 在
  `~/.opencode/bin/opencode` 且 `opencode acp --help` 确有 ACP 服务子命令，可直接连接；
  `claude` 2.1.332 与 `codex` 0.174.0 在 `/opt/homebrew/bin`，但 `claude-code-acp`、
  `codex-acp` 适配器不在 PATH（界面对这种情形显示本体已检测到、并给出
  `npm install -g @zed-industries/claude-code-acp` / `@zed-industries/codex-acp` 安装命令，
  本应用不自动下载）；`gemini`、`goose` 未安装，按候选入口展示为未安装。
- observed（发现范围）：PATH 各目录加 well-known 目录 `/opt/homebrew/bin`、
  `/usr/local/bin`、`~/.local/bin`、`~/.opencode/bin`、`~/.bun/bin`、
  `~/.npm-global/bin`、`~/.cargo/bin`、`~/.volta/bin`、`~/.deno/bin`
  （GUI 启动时 PATH 常残缺，故另加这些目录；子进程 PATH 同样补齐）。
- 早期设计（已被2026-12-11统一设置与Full access扩展替代）：会话目录为项目目录（未选项目时为 HOME）；代理的读写路径
  规范化后必须位于会话目录内；授权策略三档，默认「询问我（推荐）」，
  另有「自动允许」「自动拒绝」；客户端能力声明 `terminal:false`
  （收到 terminal 请求时以 -32601 回答）；发送给执行的重构提示含文件相对路径列表
  （跳过前 N 个之后前 200 个），代理在会话目录内自行改文件。
- 候选入口（界面按此顺序，参数为该程序实际子命令/标志）：
  OpenCode=`opencode acp`；Claude Code=`claude-code-acp`；Codex=`codex-acp`；
  Gemini CLI=`gemini --experimental-acp`；Goose=`goose acp`；另支持自定义命令
  （文本框或文件选择，支持引号参数拆分）。


## 本轮（Swift 复刻版）补充：技术栈与本机智能体直连

- 本构建按使用者要求改用 **Swift 6 + SwiftUI + Concurrency（async/await、actor）+ Observation（@Observable）**（`app/Package.swift`，swiftLanguageModes .v6，macOS 15+），替代上一轮的 Rust 控制台实现；界面与行为参数仍以本表为准。
- Codex 直连（observed，本机实测 2026-12-09，codex-cli 0.174.0）：使用者所述「codex cli 不能用」的原因是其配置走自定义端点（`~/.codex/config.toml`：`model_provider="custom"`、`base_url="http://127.0.0.1:15721/v1"`、`requires_openai_auth=false`，`codex doctor` 显示 reachable、21 ok），`codex login status` 的 "Not logged in" 在该模式下不影响使用；把 Codex 当 OpenAI 兼容 API 在应用内填 Key 必然失败。正确方式与 Craft Anything / t3code / Zed 相同：直接拉起已安装的 CLI 子进程并沿用其自身配置。Codex 无原生 ACP 子命令且本机未装 `codex-acp`，故回退实测的 `codex exec --json --skip-git-repo-check -s workspace-write -C <项目目录> "<提示词>"`（当时使用stdin=/dev/null；此旧调用方式已被下方2026-12-11修复覆盖）；JSONL 事件 `item.completed`（`item.type=agent_message`）即回复正文，实测回复「收到」。Swift 冒烟测试 `codexExecSmoke` 通过。
- OpenCode ACP（observed）：Swift 版 `ACPClient` 对本机 opencode 2.2.7 的 `opencode acp` 完成 initialize/session/new/session/prompt 交换并收到「收到」（冒烟测试 `opencodeACPSmoke` 通过）；协议版本、能力声明与权限策略同上表 ACP 节。
- Claude Code 回退（derived）：本机 `claude-code-acp` 不在 PATH，故用 `claude -p --output-format stream-json --verbose --permission-mode acceptEdits` 直连，沿用本机登录。
- 本机模型现状（observed）：`~/.lmstudio/models`、`~/.ollama/models`、`~/.cache/huggingface/hub` 等常见目录未发现 .gguf，`llama-cli`/`ollama` 不在 PATH，本地端点未运行——界面如实显示「未检测到」，选择 GGUF 文件后可走 llama-cli 通道。
- 新增测试（`app/Tests/ConfutionAppTests`）：隐写往返（zlib+XOR+分片轮询+载体格式+CRC32，此轮修复 CRC32 无符号溢出）、扫描黑名单、Dart 跳过规则、Pod 三策略、OC 整词替换与过滤、注入比率/过滤/平坦化阈值、Swift 命名与系统类过滤、智能体发现；另有默认跳过的真实智能体冒烟测试（`CONFUTION_AGENT_SMOKE=1`）。

## 本轮补充：检测本机智能体按钮修复（本构建扩展）

- 根因（observed）：「检测本机智能体」按钮原位于列表下方、长滚动页底部，
  点击后仅在底部全局日志留一行「已重新检测本机智能体」—列表在按钮上方
  且不在视野内，看起来像没反应；Settings 页的同名按钮更没有列表界面。
  版本探测原为串行、每项 10 秒超时，慢的 CLI 会让界面像卡死。
- 修复：按钮移到面板顶部，汇总文字与上次检测时间紧跟其下，列表按
  「已安装 / 未安装」分组紧跟按钮（API 管理页与 Settings 页共用
  `AgentListView`）；检测中按钮禁用并显示转圈；探测改为并行（5 秒超时）。
- 发现范围扩展（derived）：除 PATH 外增加 `~/bin`、mise/asdf shims、
  bun 全局 `.bin`，并展开 nvm/fnm/volta/mise 的版本管理器 glob 目录
  （`~/.nvm/versions/node/*/bin` 等）—GUI 从 Finder 启动时 PATH 残缺，
  这是漏检的另一来源。本机实测（干净环境截图）：OpenCode、Codex、
  Claude Code 三个已安装智能体在 `env -i` 下仍能检出。
- 候选目录从 5 个扩到 14 个：新增 Qwen Code、Crush、Aider（均可直连：
  Qwen `--experimental-acp`、Crush `--acp` 为文档参数、标 derived；
  Aider 用 `--message --no-auto-commits --yes-always`）与仅检测类
  Amp/Kimi Code/Muse/Cursor Agent/Devin/Kilo Code
  （ACP 参数未在本机核实，界面明确标注「仅检测到」，执行时拒绝空参数
  启动并提示填自定义命令）。未安装项显示安装提示命令。
- 新增测试：注入式 finder、glob 目录展开、重检测汇总与选中首个已安装项。

## 本轮复核（Deep mode，本轮实际重新执行并逐个等待）

- `core_target_open` 外层主程序 `/Users/Zero_D_Saber/Downloads/confution-3.0.0-macos-arm64`
  （`t_aac8e9170630`，SHA-256 `aac8e917…9861`）后，`native_strings_find` 对
  `make_request`（ev_6f0699bdf17c9213e4f44b08419faf85a9a488ac81a610e2d0e8181468efc905）、
  `find_source_files`（ev_a648e8f770e9184f146795d4c75bbf1bb5c11b9f9e83f7cef8aefa8af7a35ff3）、
  `max_consecutive_failures` / `steganography` / `constant_bin` 均为 0 条——外层是
  PyInstaller/Nuitka 启动器，业务常量不在其数据段。
- `core_target_open` 内嵌主体 `reference/analysis-input/confution-inner.bin`
  （`t_969f10a67b5c`，SHA-256 `969f10a6…884d`）后同名搜索全命中 `constant_bin`：
  `make_request` 5 条 ev_e2bfc49a0c7bf5a61dfb8c68d6253a2c8cfa7a488769f308985b01f2f28ea103、
  `find_source_files` 10 条 ev_c7378a5e1000b833ca0bf2b1037eeca48e42205e89e256387a7b4c639335441b、
  `max_consecutive_failures` 2 条 ev_eae12e60495bf0413383127a099bbb2158d9a3d05e10a6faff82ce7f0219d348
  （@0x102382742 / @0x10238af81）、`steganography_core` 7 条 ev_f1a39537…、
  `extract_class_names` 2 条 ev_269fe557…、`execute_rename` 3 条 ev_c13f159b…。
- 跟引用：`native_functions_search` 定实现（`make_request` ev_c12a996d… →
  `_impl_…make_request` @0x1004aab44，`_MAKE_FUNCTION` @0x1004940ec；
  `find_source_files` ev_d8c47744… → @0x100c1c048 / 主体 @0x100c1c168；
  `_record_failure` ev_ede9f72d… → @0x100c18dd4 / @0x100b7cc10；
  `split_data` ev_590ffb69… → @0x1004b9528；
  `extract_class_names` ev_c0738175… → @0x100ca6730；
  `execute_rename` ev_17e85ec3… → @0x100bff014）；
  `native_function_references_list` 其唯一入边 `_MAKE_FUNCTION_…make_request`
  指令 @0x100494128（ev_e5ebf0eafd7936e14df79bfaa8aa46f111ccdf86d68b87c8e547b2f345a11a16）。
  `native_xrefs_list` 对 constant_bin 串 @0x102382742 为 0 引用
  （ev_db596fd33fa92ebe7d8726ab33a1225b5d41652d5f5023b92fbd9dc8fd72d42b）——
  Nuitka 按常量表索引访问，数值按常量表解码核对（同前）。
- 逐个 `native_function_pseudocode` 并等待每个结果：上表全部 33 个地址本轮均已
  重新读取，证据 ID 与表内逐字一致（含 `find_source_files` 包装器/主体、
  `make_request` @0x1004aab44、重试调用方 @0x100e405f4/@0x100b74448、隐写四函数+
  `_allocate_chunks` @0x101c71154、Swift/OC/Pod/注入/配置函数、两 `_record_failure`
  与两 `__init__`）。结论：表内数值/公式/规则不变；本轮构建改动仅为把两处写死
  的重复值改为引用反编译常量——并发上限 `1...30` → `ConfutionConstants.concurrentLimitRange`
  （`Views.swift`，源 `_create_session` @0x10049f44c）、限流窗口字面量 `60` →
  `TimeInterval(ConfutionConstants.rateLimitFallbackPerMinute)`（`Agents.swift`
  `waitForRateLimit`，源 `_check_rate_limit` @0x1004a7ae0，`timedelta(minutes=1)`），
  值不变（30 / 60）。

## 本轮补充：深色 / 亮色模式切换（用户追加要求）

- observed（本轮 Deep 复核）：内层主体含主题模块名 `ui.themes`、
  `ui.themes.dark_theme`、`ui.themes.light_theme`、`ui.themes.theme_base`、
  `ui.themes.theme_manager`（`native_strings_find "theme"` 312 条中前 20 条，
  ev_8ce86a29e5ca94f4bb1c51044a8f362719c62013bb4f87aeffe5d0ef9a6e266b）；
  `AppConfigManager.get_theme` 实现 @0x1003de9a8（`native_functions_search`
  ev_018a4a94… 定位 `_MAKE_FUNCTION` @0x1003d5d20 → `_impl_…` @0x1003de9a8，
  `native_function_pseudocode` ev_f5e120421612c2c191da8404555385d28f32179f5c469fe44cf4f8bb82b3675b），
  另有 `set_theme`（constant_bin @0x1022f87b9）。
  此前常量表解码的 `default_config` 为 `{"theme": "dark", …}`（见上表
  配置默认值节），即原版默认深色主题，12 张参考图均为深色。
- 本构建实现（SwiftUI 原生方式）：`AppThemeMode`（dark/light/system）为
  `@Observable AppState` 状态，经 `.preferredColorScheme` 应用到整个窗口；
  工作台配色改为随外观自动切换的动态颜色（深色值与原版截图取色逐字不变，
  亮色值按同一蓝灰色系推导使面板层级一致）。切换入口两处：侧边栏底部
  一键深/亮按钮（切换到当前屏幕状态的对立显式模式），Settings 页
  「外观」面板的 深色模式/亮色模式/跟随系统 菜单。选择经 UserDefaults
  键 `confution.themeMode` 持久化，下次启动恢复（`set_theme` 的对应实现）。
- estimated：原版 `light_theme` 模块的具体色值本轮未解出（Nuitka 常量表
  未逐项解码亮色模块），本构建亮色配色（背景 #F4F5F7、面板 #FFFFFF、
  边框 #D8DDE6、字段 #EFF2F6、主文字 #161B24、次文字 #5D6878，强调蓝
  #1E6FF2 与深色相同）为推导值，已在 mechanics.json 标 estimated；
  深色配色为截图取色 observed，不是估计。
- 截图：`--screenshot` 默认仍渲染深色（与原版参考图一致），新增
  `--theme light|dark|system` 显式指定；截图指定不写回持久化选择，
  不会覆盖用户已保存的外观。实测截图：shots/theme-dark.png、
  shots/theme-light.png、light-injection/stego/pod（亮色三页均可读，
  无残留深色块；Pod 表头在亮色下仍为深色底，与原版深色表头一致）。
- 顺带修复（observed）：`probeAgentVersions` 以前只在 `redetectAgents`
  的后台任务里清除 `agentsDetecting`，两个重叠探测时标志位可能残留
  （对应测试 RED）；改为探测结束时在函数内清除，19 个测试全过。

## 本轮复核（Deep mode 实际重新反编译，逐个等待伪代码结果）

- 先 `core_target_open` 外层主程序
  `/Users/Zero_D_Saber/Downloads/confution-3.0.0-macos-arm64`
  （`t_aac8e9170630`，SHA-256
  `aac8e91706308da0922fe0daa8f05788e8b9c9d204e49fefe8b8c92e28c49861`，
  31543024 字节）。`native_strings_find`（limit=5）对
  `find_source_files`（ev_2da0e38f470f7627b3746faf744674f5448f8c11d240ebc6dce0bc27e84d0cfe）、
  `make_request`（ev_9affce7de8f374b27db31ddb8e064fdfa576d116c1c940d452d28d841ad0dcbd）、
  `split_data`（ev_d7c22dd95c72a667c772baf0ddc3820869ad194386c53aec8467aa3be3b339ac）、
  `prepare_payload`（ev_8c0449f737585b3b790b2e34b1b0ed0dee9481b79bccdd47d9d707097a3318e8）、
  `extract_class_names`（ev_e793ebaaba567e1dc9a71e8ca49451bf5cce9251d85788c183772e781c98ef6f）、
  `execute_rename`（ev_4a9c998d9730897acb2a618e91f021c29f9634a3fdb43453e36abd9e19e2dc39）、
  `开始AI重构`（ev_555b62a89fffdf7b9451a6f9109f2c5daac19d698ce6b72f3caf7e7cc97dda21）、
  `混淆复杂度`（ev_e4b5461fed7c81d87897164f8015d971df7b29a6fafcff037414c77f8e4f53e7）、
  `注入比率`（ev_29831b830f33654d217df5a5a3767482f888c9329f819d5f96f3bbeb98c33f3c）、
  `控制流平坦化`（ev_67ae0093b195210ddca14c8c84b3ef6de3943a1badca86013ccf6bc2b5a97502）
  均为 0 条——外层只有启动器代码，业务常量不在其数据段。
- 再 `core_target_open` 外层内嵌的主程序主体
  `reference/analysis-input/confution-inner.bin`（`t_969f10a67b5c`，SHA-256
  `969f10a67b5c8fddb5b5d3b59b4b38a7824a15a6a57c13de3f36d091230e884d`）后
  `native_strings_find` 同名搜索全命中 `constant_bin`（本轮证据）：
  `find_source_files` 10 条 ev_5b9e9e65705c65ae6d858ba44ddac35c3a457781b00b14423860b89b94552e31、
  `make_request` 5 条 ev_2c00401be6206461ee9f6dc34ceccc309dd6bdc95d212d49377a080beb1e2a1c、
  `split_data` 3 条 ev_066650efd77ace8e56d120c62b2115fb40fee231e5381a14b3ccdefbf7c7b6c2、
  `prepare_payload` 3 条 ev_f0aa95723a1492f5cb3336cc43e07f9498522da26fe7b1584ef041a14721dae8、
  `extract_class_names` 2 条 ev_55d99672c4981b01e03ed12d12cf195a0795463a5b09970c5f606b9f3642f63d、
  `execute_rename` 3 条 ev_fdbd3d3af0195d7e9438c881a45466ba38dff7b186d45c8970c386d96d20cb29、
  `开始AI重构` 4 条 ev_f38e437f160381b3742e2f870b8660bf7210aeb2663e41527f6a37f54cc440a0、
  `混淆复杂度` 1 条（@0x102450dc4，ev_980072128b8953ec55a85a40b8a6963ec268736d4514ae2a3e2fbe5ab9a1c50f）、
  `注入比率` 6 条 ev_824119459f11e1e2ad36dd13b116c8d531d6af359d2d4aac8aa08f218299c443、
  `控制流平坦化` 7 条 ev_af539eece53c8e52d0dfab0fb1c5636e47ecf07a66b395739d6d493d8827ac45、
  `find_dart_files` 3 条 ev_f8fa43b2073a6a021137ccbfe86260b50bb6f11db38e05c5600a5ee37044f8de、
  `_record_failure` 4 条 ev_5cba3d200753c462b32cdbae51d6e81a75bf1299dc3d05231bcc36d2ed2d36e0、
  `_check_rate_limit` 2 条 ev_e1540e2461b9290f3b12fd4fdd24f426b8eee4c1954c7e7d024a79f684903a1a、
  `_create_session` 2 条 ev_5927add34045e1f46295a5328978eed7e2a53a654b892e4052cedb03a7c1ed58、
  `max_consecutive_failures` 2 条（@0x102382742/@0x10238af81）ev_8e423cb42d3f61148582a936e0a2f698b38481caa26caab641fb602f41c996dd、
  `ui.themes` 19 条 ev_cfd5de9b5082c3c2c66d5f7f0019261591f87c33ee5af3e03f03620e61217cec、
  `dark_theme` 7 条 ev_fadfaf92e2887a112dec00af7b52b175e3035b31809e8e06a60e5a22a102e3f6。
- 跟引用（本轮）：`native_functions_search` 定实现——
  `find_source_files` ev_043a55aacc973178b8436ad8455b93ae90f9345ebfda55da052bfc6b9bd3d650
  → refactor 实现 @0x100c1c048 / 生成器主体 @0x100c1c168；
  `make_request` ev_388916a60d39a613a036b7c1283cae0199411c897c8924a1b52429bca5937f02
  → `_impl_…make_request` @0x1004aab44；
  `split_data` ev_b6cc816452bf7495e4ee16e13f23767f83c8407cc280b0c17cdeaf6fa550112f → @0x1004b9528；
  `prepare_payload` ev_d212a08783774ad1e1a9719b5980619cfb48a1672062534492f9c3065fe23bc3 → @0x1004b7cb4；
  `extract_class_names` ev_d363276fd8ab9bf63826ce7960f5a26594c053ef919d1dfa4c94b33e61ef2917 → @0x100ca6730；
  `execute_rename` ev_68381ca4de0513b062021d5c77c4c84e763ca87532ff9b2c66eda4edbf10b3ba → @0x100bff014；
  `find_dart_files` ev_e3ef8186c36dc7cb6c58d0d40a20cb6d7ffe94277d6862eec00790f2c8191689 → @0x100b5f430/@0x100b5f560；
  `_record_failure` ev_e0dbe35256f73c9a46dd355a04fd8444b1f52776b970387aaa637cf6ecbe0747 → @0x100c18dd4/@0x100b7cc10；
  `_check_rate_limit` ev_474020577d3fe94665312f91289a3b35c5994b752c55aa4e3174a9f9192f867d → @0x1004a7ae0；
  `_create_session` ev_ba7626216477d4fe6d5111924fc6265513af570917dd682ce36e3597d5c90c4a → @0x10049f44c；
  `_xor_encrypt` ev_a2447abd916a25d22841b54234bc1439bca020cc937c32e9b87edf979a36f116 → @0x1004c274c；
  `create_carrier_payload` ev_dcd24a340cd77a24ac9caccd7a256c8bd200b971243bad8193ac418f12be90c7 → @0x1004ba560。
  `native_function_references_list`（incoming）显示各实现唯一入边均为其
  `_MAKE_FUNCTION` 数据引用：`find_source_files` @0x100c0cf18（ev_73e7fa2ba037f9b1232fa2c830923c40d27087005c823d97eeb046ca36d9576d）、
  `make_request` @0x100494128（ev_e5ebf0eafd7936e14df79bfaa8aa46f111ccdf86d68b87c8e547b2f345a11a16）、
  `split_data` @0x1004b678c（ev_71a5462e80595951af7c28f37b574f2f2654328dd2d7f44cb72174352d95af0f）、
  `prepare_payload` @0x1004b6734（ev_8150c4113aa6dce0eadcd600ee6e003678df5308a948117845bddf3f8503886c）、
  `extract_class_names` @0x100c8aee0（ev_bd6d5bb43e511c6c5d4b101997ab7eea897450aa27959480d9640a941fbb16f2）、
  `execute_rename` @0x100bdcd60（ev_7ced8712ee56811cd1aa43df5d930e8b372e381821ca466ea0fec32648427108）、
  `find_dart_files` @0x100b5c818（ev_8117cad672fe6c7a2a743b4749187fb766f55a8e4041f234209d2d9e4ed2fa77）、
  `_record_failure` @0x100c0ccdc（ev_e08f5b8d3d50c297f0db7321c607b0c0dcef957e72b730ec16b439f7b18f8ac1）、
  `_check_rate_limit` @0x100494020（ev_15a2bed12768c5d1f7761ca4f15c279682da5d3c214c2140fe4d8e92b37d7130）、
  `_create_session` @0x100493c28（ev_87e76a65f8c2891e33c51804429ef622034482099b700c3380f5a2bba37704f1）。
- 逐个 `native_function_pseudocode` 并等待每个结果（本轮重新读取，ID 与上表逐字一致）：
  `find_source_files` @0x100c1c048 ev_36d47f6a… / 主体 @0x100c1c168 ev_50af5c7a…、
  `_analyze_and_chunk_code` @0x100c2d4ac ev_837c5304…、
  `make_request` @0x1004aab44 ev_9fa12405…、
  `_get_weighted_api` @0x1004a3f98 ev_b223d05d…、
  `_check_rate_limit` @0x1004a7ae0 ev_c6b33173…、
  `_create_session` @0x10049f44c ev_8723f568…、
  `_process_chunk_with_api_tracked` @0x100e405f4 ev_f1a34ba9…、
  `_call_api_for_dart` @0x100b74448 ev_eddcf430…、
  `_split_code` @0x100b71840 ev_c4d821cd…、
  `prepare_payload` @0x1004b7cb4 ev_e5c8db92…、
  `split_data` @0x1004b9528 ev_1d0a16da…、
  `_xor_encrypt` @0x1004c274c ev_27186b6c…、
  `create_carrier_payload` @0x1004ba560 ev_99f6de72…、
  `embed_to_file` @0x1004bc26c ev_7db7446a…、
  `scan_carriers` @0x100c71038 ev_c3c8f97b…、
  `_allocate_chunks` @0x101c71154 ev_c0a4ba09…、
  `_generate_loader` @0x100c82578 ev_8baa046e…、
  `extract_class_names` @0x100ca6730 ev_6daaf44a…、
  `_safe_replace_method` @0x100c5ac30 ev_192e86b0…、
  `execute_rename` @0x100bff014 ev_790ab5fc…、
  `auto_generate_names` @0x10181af18 ev_302de78b…、
  `base_strategy.__init__` @0x100443498 ev_b425e23c…、
  `get_refactor_config` 群 @0x1003e2a60 ev_abaca7cd…、
  `load_refactor_config` @0x1003fa1c8 ev_e73335d0…、
  `_validate_and_merge_refactor_config` @0x1003fd824 ev_db37b81d…、
  `get_ai_refactor_config` @0x1003dfee0 ev_4b82f7bd…、
  `find_dart_files` @0x100b5f430 ev_81f4edec… / 主体 @0x100b5f560 ev_3165b70b…、
  `_record_failure` @0x100c18dd4 ev_ef8ce8e9… / @0x100b7cc10 ev_8f94c5a3…、
  两 `__init__` @0x100c0d654 ev_1d93a6a0… / @0x100b5d384 ev_db2f2790…、
  `get_theme` @0x1003de9a8 ev_f5e12042…（完整 ID 见上表）。
  结论不变：扫描 `endswith(.m,.mm,.swift)`+黑名单、无文件数上限；重试 3 次、
  `base_delay=2s`、超时 300s、`temperature=0.3`、`max_tokens=8192`（重试在调用方
  @0x100e405f4/@0x100b74448，不在 `make_request` @0x1004aab44 内）；限流回退
  60/min、60s 窗口（`_check_rate_limit` @0x1004a7ae0）；并发夹紧 1..30
  （`_create_session` @0x10049f44c）；连续失败警告 5、停止 15
  （`max_consecutive_failures`，两 `__init__` 常量 `l\x0f`）；Flutter 上限
  50000、跳过 15 目录（`find_dart_files` @0x100b5f430）；Swift 最小类名长度 7、
  系统类前缀表（`extract_class_names` @0x100ca6730）；隐写
  sha256+zlib(6)+重复密钥 XOR、`DEADBEEF53544547`+BE32+BE16+分片+CRC32、
  核心分片 65536 / UI 默认 4096（`prepare_payload` @0x1004b7cb4 …
  `split_data` @0x1004b9528 … `_xor_encrypt` @0x1004c274c）；
  注入复杂度 1-5 默认 3、比率默认 30%、平坦化 ≥4（`base_strategy.__init__`
  @0x100443498）。
- 本轮构建改动（值不变，只把写死字面量改为引用上述反编译常量）：
  `ProcessRunner` 默认超时 `300` → `Double(ConfutionConstants.requestTimeoutSeconds)`
  （`Services.swift`，源 `make_request` @0x1004aab44）；
  llama-cli `--temp "0.3"` → `String(ConfutionConstants.temperature)`
  （`Agents.swift`，源 `_call_api_for_dart` @0x100b74448）；
  API 对话框 spinbox 范围由字面量改为新常量
  `apiDialogMaxInputTokensRange=1000...200000000`、
  `apiDialogMaxOutputTokensRange=1...100000000`（observed 上限 100000000）、
  `apiDialogWeightRange=1...10`（`Constants.swift`/`Views.swift`，源
  `ui.dialogs.api_config_dialog` 常量组）；并发数标签与请求参数说明、
  Flutter 50000 文案改为插值引用 `concurrentLimitRange`、
  `temperature/maxTokensPerRequest/maxAttempts/retryBaseDelaySeconds/requestTimeoutSeconds`、
  `flutterMaxInputTokensDefault`（`Views.swift`）。


## Final native fixes (2026-12-10, rebuild extensions)

These are implementation choices, not original-program parity claims.

- Process invocation uses `posix_spawn` with a new process group. Cancellation
  sends SIGTERM to the group, then SIGKILL after 0.5 seconds while the job
  remains active. Pipe drainage and waitpid use dispatch threads; Swift tasks
  suspend. A timeout always returns failure, including a runtime that exits 0.
- Explicit GGUF selection is validated and kept even outside discovery results;
  nonzero runtime exits and empty output fail instead of returning candidate code.
- Save persists version 1 user choices and provider credentials to the local
  macOS login keychain. Tests and screenshots inject memory storage. No
  generated code, secrets, logs or model binaries are stored in project settings.
- Apply candidates respects the main/custom directory choice. Custom output
  preserves source-relative paths; both modes reject resolved source paths
  outside the original project root. Existing destination files are backed up
  before replacement; failed writes keep their candidate for retry.
- Screenshot capture hosts real controls in an inactive NSWindow, draws 120
  frames using a Combine timer, and saves the frame view as PNG. System theme
  inherits the macOS appearance. Dark background #0D1117, field/panel #161B22
  and blue #1F6FEB come from raw reference pixels. Light palette is estimated.

Original code-switch wrappers were decompiled at create_code_switch_tab
0x1016c0ddc (ev_8ac578ec9633e7ec3251236c20dfa856a442b25748dc41e3eadb2249f9821067)
and _start_code_switch 0x1016c6c2c
(ev_47b3bd4945483d83871992cdee0d4e2542344b5490c8f4f81785fd659f546a5e).
They confirm target-directory validation and a CodeSwitchWorker launch; the
complete worker algorithm is unverified. The rebuild's custom candidate export
is explicitly its own reviewed behavior rather than a claim to reproduce that worker.


## Full refactor start location (2026-12-11)

The original basic configuration page has no start button. The green
“开始AI重构” button is in 全量混淆 → 执行控制 → 操作控制, as visible in
reference/execution.png. Confirmed against the inner program string at
0x10244b968 (ev_f38e437f160381b3742e2f870b8660bf7210aeb2663e41527f6a37f54cc440a0)
and the decompiled execution-page constructor create_execution_control_tab
0x101697bcc (ev_94835260e914671eb6e85399ef76911572714b14de59ad473be7c1b61abeabe8;
MAKE_FUNCTION reference 0x1016862b0, ev_9474bb5fa9ceefaf9ace7cbd5ab92e115427b8583a6a379a1f481ccf73850681).
The reconstruction already keeps the button in FullExecutionView, bound to
startRefactor(source: "full"); this feature was not removed.

The shared log's empty-content width collapse is a reconstruction bug:
a native hosting regression test measured 732 → 102 points after clearLogs,
with a 315-point horizontal shift. The log viewport and outer panel now fill
the proposed width; clearing content preserves bounds and adding another log
still fills the pane. This is a layout correction, not a new original parameter.


## User-requested layout override — native toolbar (2026-12-11)

Refresh and Save have intentionally moved from above sidebar navigation into
native SwiftUI window toolbar items. This differs from the supplied original
screenshots at the user's explicit request. Refresh retains the original rebuild
per-section dispatch; Save retains saveConfiguration. Command-R and Command-S
invoke those same actions. No original processing constants changed.

## User-requested model and agent selection (2026-12-11)

This is an intentional interaction change, not an inferred original rule.
The original manager's weighted strategy is documented above at
`_get_weighted_api` 0x1004a3f98; this rebuild now presents explicit single
selection because the user asked to choose their preferred configured agent.

- `selectedConfigID` identifies the configuration being edited;
  `activeConfigID` identifies the one used by all refactor entry points.
  Editing a different row does not change the execution choice or its URL.
- The native menu and “用于任务” buttons accept enabled, complete configurations.
  Incomplete and disabled entries explain their status. “已配置” only describes
  local completeness; it does not assert valid credentials, login or connectivity.
- Local configurations persist their own `agentName` and optional `agentCommand`.
  Selecting a detected agent while editing a cloud configuration adds a local
  configuration instead of overwriting that cloud configuration.
- Execution captures configuration, detected agent, custom command, llama path
  and GGUF discovery results before starting its asynchronous task. Running work
  cannot be retargeted by changing a global Settings choice or editing another row.
- Missing, deleted or disabled active entries never fall back to another provider.
  The user must choose again. The choice is locked while work is running.
- Version-two saved settings retain the active choice. Version-one settings migrate
  the previous selected ID and copy the previous global agent/command into each
  legacy local configuration, preserving its former effective routing.

Implemented by `ExecutionSelection.swift`, `ExecutionChoiceView.swift`,
`WorkspaceConfiguration.swift`, `FullAPIView` and `AppState.startRefactor`.
Existing original request limits, retry constants and processing algorithms are
unchanged. Live cloud/local generation remains unverified in this UI change.

## 2026-12-11 并发执行续作

- 依据：_create_session @0x10049f44c 的并发夹紧1..30与上方
  get_concurrent_status 的文件级并发证据。重新调用
  _calculate_max_concurrent @0x100e373b8 等待300秒超时；
  get_concurrent_status @0x1004ad488 的进一步查询也等待300秒超时。
  不将所选单API的有界任务组称为原版完整调度算法。
- 实现：MainActor只提交候选和状态，结构化任务组维持文件上限；
  文件内部处理步骤及代码块顺序不变，ProjectCompilation仍串行交换/恢复源码。
- 连续失败按完成顺序统计，成功归零，5次警告，15次停止排队并取消在途任务。
  取消结果不算失败，也不进入候选；结束状态分别显示取消、失败停止、正常完成。
- 停止后等待旧任务清理完成才允许重新开始，避免旧任务覆盖新任务状态。
- 速率限制在每次休眠返回后重新读取actor的时间戳列表，避免并发等待者覆盖彼此记录。
- 验证：隔离HTTP生成替身证明并发重叠、上限2及配置夹紧1/30，
  候选内容完整且原源码不变；取消迟到结果、主动取消、连续失败重置/停止
  和滚动窗口限流均通过。完整Swift suite119项通过；未调用真实提供方。

审查修复均由失败用例复现后改正：LineStreamProcess停止锁存跨越进程启动；
ACP关闭后禁止重启/新请求，取消会关闭会话并释放等待；停止撤销授权会话、
关闭提示且拒绝晚到的写入；运行与清理期间禁用/拒绝应用候选和重试。
原版调度两次反编译300秒超时，完整调度仍estimated；最终rebuild_check
通过构建与真实窗口截图，179参数表可读，但运行等价性仍未经测量，不能自动解决。


## 2026-12-11 启动修复与词表补齐

启动修复为本构建扩展，不冒称原版规则：Start固定本次模型/智能体、目录、黑名单、跳过数和增量勾选，先异步重扫再进入统一重构管线；扫描前后、等待响应、校验、失败和完成均显示在执行控制。原版start_ai_refactor @0x1016b833c 本轮伪代码查询等待300秒超时，未据此推断原版启动流程。恢复配置不含扫描结果的问题由生产Start入口的隔离智能体测试复现并修复。原源码只在用户应用候选时更新。

本机Codex/Claude输出修复也是扩展：独立读取stdout JSONL与stderr，等EOF和输出消费者完成后返回真实退出码；避免错误隐藏、stderr管道阻塞与最后响应丢失。停止锁存仍跨越启动；扫描取消后不调用提供方。

Swift词表依据原始ARM指令与常量（derived，未做原程序运行差分）：
- _init_default_word_lists @0x100c90288，ev_1ae64f1880c4dd6121f215ecb237c79e9a01625a00490a807e1e3e509ce3729f；_load_word_lists @0x100c92908，ev_128afaeb0f0af0a5d2508380ef47bc3af5712b35461e16616f7d5b0f46d98557。
- 八词表键位于0x102395ec1；路径字符串0x102395b47起，ev_91140c66475d78334ce219847891f4e4d46728dc6b4ec5f8d2366cd0645e11d7。文件名为ios_suffixes.txt、business_domains.txt、nouns.txt、verbs.txt、adjectives.txt、tech_terms.txt、animals.txt、colors.txt。
- 缺失文件填入已恢复默认词表；已有空词表保持为空，生成器继续走既有回退链。读取后逐行strip并过滤空行，保留大小写、顺序与重复词权重。readlines调用@0x100c93158、strip@0x100c93624/0x100c93730、LIST_APPEND1@0x100c93764。
- UI选择词库文件夹及路径持久化是本构建的便利用法；未选择继续用同一套内置词表，选择后每次生成重新读取。损坏的UTF8或访问失败会明确报错，不假装用了自定义词库。
- _load_word_lists伪代码调用等待300秒后超时，_init_default_word_lists另行请求同样等待300秒后超时；不把原始汇编称为成功Ghidra反编译。更复杂配置、Unicode边界与完整随机输出等价性仍未证明。

最终审查补修：直连进程复用ManagedSubprocess的独立进程组、TERM及500ms后KILL，
等待两路输出与消费者完成才返回；停止早于启动时仍拒绝运行。
ACP独立排空stderr，并在停止时有界排空现有诊断；关闭请求先于等待诊断，
避免晚到授权或新请求。两条ACP路径在成功和失败时均等待输出消费。
新增停止/ACP大诊断回归先失败再通过，完整131项隔离测试通过；
构建、打包、严格签名和Craft真实默认页截图通过，未验证真实模型提供方。


## 2026-12-11 统一设置与 Full access（用户要求的扩展）

这一节覆盖此前本机智能体扩展的旧默认权限和界面入口，不是从原版反编译出来的规则。原版服务商常量保留；新工作区界面依次提供本机智能体、OpenAI兼容自定义服务，已有明确配置和任务选择保留。

- 权限：默认自动批准；恢复版本1/2/3的配置也设为自动允许。Codex执行使用`--dangerously-bypass-approvals-and-sandbox -c approval_policy="never"`；Claude使用`--dangerously-skip-permissions --permission-mode bypassPermissions`；Aider使用`--yes-always`。Gemini/Qwen使用`--approval-mode yolo`，Crush使用`--yolo`，Goose环境`GOOSE_MODE=auto`，OpenCode环境`OPENCODE_PERMISSION={"*":"allow"}`。已检测但没有已确认执行协议的工具仍明确显示不可执行，不将它们称为完成支持。
- ACP按option kind选`allow_always`其次`allow_once`，回传真实`optionId`；优先选择服务端提供的full/edit模式。执行会话允许规范化后的工作区外路径，读写仍经过任务授权和关闭检查。Full access确实允许智能体自身访问临时目录以外的文件；应用不保证代理在应用候选前绝不改动其他文件。正常候选流程仍从临时工作区开始，结果经过合并校验供执行页应用。
- 模型和档位按配置保存，任务启动固定快照。Codex传`--model`和`model_reasoning_effort`，Claude传`--model`和`--effort`，Aider传`--model`和`--reasoning-effort`。空值沿用智能体默认值。
- Codex通过app-server的`model/list`读取元数据，不开启模型回合；保存模型ID、默认模型标记和各模型支持的档位，缓存也保留逐模型档位。Claude提供CLI模型别名与档位，账号可用性由CLI决定。ACP按服务端`configOptions`的model/thought_level分类读取，先设置模型、再用更新后的选项验证档位，支持`config_option_update`通知以及旧`session/set_model`。未知显式选项报错，绝不悄悄忽略。
- 读取ACP模型元数据使用唯一空临时目录，结束后清理，禁用读写文件能力和回调，不发送prompt，15秒超时。API模型查询结果仅归属原配置ID/服务类型/地址/密钥；切换配置、删除或改连接时不显示旧结果。
- 设置为唯一管理入口，分组原生表单，分类为模型与智能体、本机模型、通用、关于；宽度680点以上配置列表与编辑表单并列，否则纵向排列。全量混淆移除重复API管理页，执行页保留任务选择与模型设置跳转；⌘,打开统一设置。
- 依据：用户本轮需求、本机codex/claude帮助、官方Codex CLI/app-server、Claude CLI、ACP会话配置协议、Aider/Gemini/Qwen/OpenCode文档，以及隔离协议/执行替身测试。未执行真实账号的模型请求；OpenCode帮助在本环境因目录写入权限失败，提权请求也失败，未绕过。


## 2026-12-11 本机智能体执行修复（用户要求的扩展）

此节覆盖旧智能体调用记录，不是从原版提取的混淆规则。Codex/Claude/ACP使用完整代码响应交付：输入已完整给出，提示不调用文件工具、不生成补丁；最终源码与诊断、思考文本分开。只接受一个完整代码围栏中的修改，或兼容智能体已修改的临时源码；空输出、相同源码、残缺/多段围栏、纯说明不产生候选。原有敏感数据还原、分块合并、语法/项目校验与用户应用候选流程保留。Aider使用单一文件编辑交付约定，原版重构规则不变。

Codex增加`--ephemeral`，使用`-`显式从stdin接收UTF-8完整提示，保持Full access与用户本机配置/登录、模型与档位。Claude同样从stdin读取完整提示，捕获成功result正文。Aider用官方`--message-file`读取临时请求文件，完成或失败均清理请求，保留`--yes-always --no-auto-commits`。Codex的`turn.failed`、Claude的`result.is_error`、ACP非`end_turn`结束原因会拒绝部分结果，即使进程退出码为0；可恢复的中间诊断不会单独判作任务失败。

托管子进程增加`POSIX_SPAWN_CLOEXEC_DEFAULT`，避免并行任务互相继承管道写端而不能收到EOF；保持进程组停止与升级终止。两个228000字节提示的并行stdin测试在修复前卡住并由截止任务终止，修复后约0.1秒完成。

依据：本机`codex exec --help`；官方`openai/codex`的`codex-rs/exec/src/lib.rs`中`StdinPromptBehavior::Forced`与ephemeral参数，以及`core/src/session/mod.rs`的`append_rollout_items`；官方`Aider-AI/aider`的`aider/args.py`中`--message-file`。原有ManagedSubprocess已将空stdin设为/dev/null，故日志中“Reading additional input”本身不是阻塞证据。`failed to record rollout items`定位在Codex内部history写入，不是本应用生成的错误；具体thread缺失原因未从用户日志证实，一次性会话避免持久化本次任务，但不宣称修复用户Codex数据库。未调用真实模型或改动用户账号配置。


后续审查补充：无修改判断在完整文件合并后执行；允许受保护声明片段原样返回而其他片段修改。源码围栏只检查字面量/注释以外的分隔符，保留Swift/Dart多行字符串里的Markdown，兼容CRLF。最终154项隔离Swift测试通过；原版规则运行等价仍未测量。独立审查未发现本轮剩余必须修复项。

## 2026-12-12 失败列表修复与策略手册（本构建扩展）

- 原版执行页仍以create_execution_control_tab @0x101697bcc和reference/execution.png为位置依据；本节不是新恢复的原版队列/持久化算法。原版编译成功移除失败条目见0x100e67b8c与PROCESSOR-EVIDENCE.md。
- 构建内红测试证明旧retryFailedFiles仅清空数组，未调用模型；两个重试按钮共用此方法，文本列表没有选择状态。刷新本身仅写日志，无证据证明刷新回调直接清空；正常开始还在扫描前清空旧结果，准备取消会丢失旧记录。
- 失败列表新增复选、多选、全选/取消选择，刷新保留记录和选择；执行页原生工具栏刷新也走同一路径。只有用户确认清空时移除全部记录，运行期间禁止清空或改选择。
- 重试取失败列表的全量或选中快照，使用记录所属原目录和语言模式、当前任务模型和黑名单；不重新套用跳过数或增量勾选。成功候选经过原统一还原/校验流程后移除对应失败，失败/取消/未处理/缺失/过滤记录保留；去重并保留先前候选。新任务在准备成功后才替换旧结果。计数报告本次成功/失败和剩余失败总数。
- 策略手册为统一打包Markdown，按原生重构、Flutter、Swift七命名策略/八词库、OC、Pod、注入、隐写、扫描/校验/请求归档，包含地址和分析边界；帮助页阅读/分享是本构建入口。完整词库为已有常量事实，没有新拷贝原程序代码。
- 162项Swift测试通过，新增失败先行回归与原生NSHostingView宽度检查；临时项目和模拟CLI验证实际只重试所选、跨项目路由及取消保留，没有调用真实提供方。原版运行等价比较仍未自动测量。


## 2026-12-12 候选审阅、日志、构建与版本切换

候选diff、逐文件原文快照复核与所选候选合并构建为用户要求的扩展。本轮初始曾默认要求实际build通过，现由下节的原版默认开关规则替代；支持父级/嵌套Xcode工程、SwiftPM与明确自定义命令，跳过不会标成构建已验证。实际构建先换入全部所选候选，统一锁内执行后还原，失败/取消/外部编辑均不标成功。候选写入位置与代码版本切换目录独立。

日志扩展：执行视口固定150点，文本最近262144字节，全局1000条/每条8192字节；智能体诊断100ms合并发布，源码响应独立不截断。diff扩展限制每份8MiB/50000行、选中原文32MiB；精细小块矩阵4096单元/总1000000单元，大块退为完整增删。

流式智能体逐行交付后不再额外积存整份原始stdout/stderr；完整源码结果由协议消费者单独收集。macOS输入管道使用F_SETNOSIGPIPE，工具提前退出产生EPIPE而不终止宿主；真实提前退出/2MiB输入回归先复现signal13后通过。此为本构建进程通信修复，不改变子进程的全局信号策略。

新恢复的代码切换语义见CODE-SWITCH-EVIDENCE.md：process_files @0x101978b34的ARM与常量0x10247c721显示完整源码路径追加.bak/.tmp；正向source->tmp,bak->source，逆向source->bak,tmp->source，auto按单一替代版本选择方向。伪代码请求300秒超时，静态推导而非原版运行证明。本构建兼容.confution-bak/.confution-tmp，有本构建备份时优先轮换该链并保留原版.bak/.tmp历史，拒绝活动链双版本/符号链接/扫描后修改，确认所选后真正轮换，不再仅保存输出目录。

## 2026-12-12 完整编译验证开关与原版默认

原版 CompilationProcessor 工程发现0x100e5d9c8在选定目录顶层找工作区/工程；实际编译0x100e67b8c在存在build_command时执行，非零退出拒绝。没有build_command时日志提示跳过并返回True（0x100e69d30—0x100e69d40载入Py_TrueStruct，0x100e6a10c缺命令分支，0x100e6b418保留返回），因此“缺工程就必须失败”是上次重建新增的严格策略，不是原版规则。

本构建的performsBuildValidation默认true，requireBuild默认false：尝试完整构建，缺工程跳过并明确标注未验证；真正编译失败仍拒绝。主开关关闭时，生成候选、批量校验与所选应用均在工程发现/构建计划/暂存前返回未验证状态，不执行自定义命令；保留响应交付/非空检查、原文快照与备份。后续复核已移除原生源码额外的单文件语法拒绝，见下节。原版未发现此主开关，它是用户要求的控制项；默认行为依据原版规则推导，父级/嵌套/SwiftPM发现仍属重建扩展。

配置版本5，旧版缺performsBuildValidation时一次性回到true/false原版默认，保留工程、方案、目标与命令。显式保存后的新开关与严格选择完整往返，不修改用户真实配置进行测试。依据PROCESSOR-EVIDENCE.md及ev_5b18c218b66a805e10a9ee67625d86a2830fc81fad5eee0f92215e3cd48cbff8、ev_cf0d1787c091cef4dfabe1ebbb11af2c982ce4dfec9c4f14fcd282876eab8879；未新增原版运行差分证明。

## 2026-12-12 编译失败结果保留

原版_validate_and_write @0x100c30824先把生成内容写入完整源码路径追加.bak，再调用编译验证；False分支仍返回False，日志提示保留重构代码供人工检查和修复，不把构建非零视为成功。字符串偏移0x22e43db为.bak，0x22e443c为开始编译验证，0x22e4452为validate_compilation，0x22e4482为保留备份提示；process_single_file @0x100c26944的0x22e40ef/0x22e4104常量说明编译失败后可修复再重试。原实际编译器0x100e67b8c的非零拒绝与缺命令跳过规则不变。

静态依据：ev_e7e0ed9cb9cec0d9eb00fa555c3a21e0fa464f54a695fc9922384712ed7e5d9a（已有Ghidra写入路径）、ev_06a7651a4261c29e154733e2ef1857da33f6af466c219c89598ec45394657edf（失败返回分支）、ev_864c1b01b27fe14133106153d83b1b56f49f23d72248ee83c4f73cbe6b18cfcb（重读常量）、ev_9e460d1e3b97689e58cc323ea61e8361d90d4e2558a7b3f770a62c0c6c4f0c11（调用方ARM）。本轮两次新伪代码请求各等待300秒后超时，不将其称为反编译成功，未做原程序运行差分。

重建生产流程在拒绝生成结果后保留失败内容到.bak，原文件在实际构建暂存后还原，计入失败并继续后续文件，既有连续失败5次警告/15次停止保持。失败内容独立于通过校验的候选；失败列表可只读预览diff，成功重试移除对应会话内容，清空失败列表释放内存而保留磁盘备份。请求失败/未交付源码/取消不生成虚假备份。备份保存失败明确提示当前会话保留。

保护扩展：已有备份/目录/符号链接不覆盖，改存唯一的.failed-UUID.bak并显示路径，源文件越出项目拒绝。普通.bak仍可被用户通过代码切换明确轮换，失败diff本身无应用按钮；唯一冲突备份不自动参与切换。正常候选仍需快照复核和当前编译开关控制的校验；不增加没有证据的自动模型修复重试。所有测试使用隔离临时工程和模拟智能体。

## 2026-12-12 成功判定复核与长行差异预览

重读原生管理器_validate_and_write @0x100c30824（原始行号约589—618）控制流：保存输出后取得compilation处理器，处理器不存在或未启用走True；启用则调用validate_compilation，False分支仍返回False。既有原编译器0x100e67b8c在缺build_command时返回True，实际命令非零退出返回False。证据ev_a6f8a88ee26b11af9b05b44c6ca56a8b4229164f1d05b8dc60cad8deb0551455、ev_06a7651a4261c29e154733e2ef1857da33f6af466c219c89598ec45394657edf、ev_cf0d1787c091cef4dfabe1ebbb11af2c982ce4dfec9c4f14fcd282876eab8879；静态推导，未做原版运行差分。新的swiftc字符串检索仅命中SwiftClasses日志文件，不将此缺少命中单独当作不存在的证明。

发现重建RefactorValidation额外运行swiftc -frontend -parse或近似括号检查，并在跳过工程编译之前拒绝。这道独立成功门槛未出现在上述原生输出校验控制流，现已移除：有构建命令则仅由真实构建结果决定原生编译校验；无命令或关闭编译则接受为未验证候选，不宣称代码可编译。空结果、缺敏感锚点、协议交付失败及快照/备份保护仍保留为本构建扩展；Flutter原版Dart analyze路径不改。

横向滚动回归复现：离屏第601行含长代码时，旧SwiftUI LazyVStack文档宽390点，小于671点视口，双轴ScrollView仍无可达横向范围。改用AppKit NSScrollView+NSTextView完整测量有界预览文档，不换行，双轴滚动条可见；差异保留两套行号和增删颜色，原文/候选各用对应行号；只读失败预览共用同一组件。真实原生视图测试验证两轴位移、末端VISIBLE_END字形可见，以及含中文/制表符的原文和候选末端，不仅检查ScrollView声明。此为用户要求的预览扩展，不是原版布局算法。

### 失败重试与备份切换兼容修复（2026-12-12）

失败输出.bak与成功重试应用时的原文.confution-bak并存，是本构建既有正常数据流；原扫描与快照检查两处一律拒绝两套后缀导致切换阻断。现优先当前应用的.confution-bak/.confution-tmp链，原版.bak/.tmp作为历史保持原状；无本应用备份时按原版链。活动链中备份与临时版本同时存在、符号链接、扫描后变更及扫描后新出现应用链仍拒绝。此优先级为重建兼容规则，不是对原版process_files @0x101978b34的新算法推断；原版地址与静态语义不改。

隔离真实生成→编译失败→重试成功→候选应用→双向切换回归、四种混合组合及保护边界通过；全量217项测试（5.794秒）、构建、打包与rebuild_check截图通过。红/绿本构建日志证据ev_0ee8254c068b519d4e827dee4d6a6ec17d345b84ef8acb8ee805b61c3c24b345、ev_35a9194455840be772af1e314bb6f92380d2d5523fcb7f06faca2dc9b1885289；非原版运行证据。完整机制运行比较保持未验证。细节见RETRY-SWITCH-FIX.md。


## 2026-12-12 成功应用后的清理（后续用户要求）

此前保留磁盘历史的记录为当时行为；当前在候选成功写入后，清理同一源码由本应用创建、带清理凭据且SHA-256未变的失败备份。每份新备份旁写入 .confution-failure.json，跨会话保留归属。仅成功生成候选、取消、应用失败、显式清空列表均不触发清理；其他文件、未标记旧备份、符号链接、手动修改的失败结果和 .confution-bak/.confution-tmp 不删除。清理出错只告警，不将已成功应用变为失败。此为用户要求的重建扩展，不是原版已验证规则。


## 2026-12-13 扩展：通用服务名称、权限队列与本机并行

本节按用户要求实现，不是原版反编译规则。兼容服务旧名称只在配置迁移兼容代码保留，用户界面使用通用名称。保存的 ID、地址、密钥、模型及任务选择不改变；版本6保存权限策略，版本1…5保持此前自动允许迁移。

本机智能体文件并发夹紧1…30，默认1；每个文件块使用独立临时工作区、CLI进程或ACP会话；同一文件代码块及完整工程编译校验依次处理。GGUF仍为1，避免重复加载模型。停止时取消全部活跃会话并否决待处理审批，文件原文保护和候选校验保持原有规则。

ACP按实际请求展示工具详情，询问模式只选择allow_once选项，没有一次性选项则取消并提示；自动模式优先allow_always。审批队列按请求ID回复，取消等待或结束会话释放等待者，迟到回复不能批准下一项。直连非交互CLI先审批整轮Full access，无法在运行中通过该协议回复逐次工具审批。系统权限、账号登录及组织策略不由本应用接管。真实账号端到端行为未在本轮验证。详见docs/AGENT-EXECUTION.zh-Hans.md。

## 2026-12-13 审查修复：当前安全行为与原版证据的边界

本节覆盖此前重建实现的相关行为；上述原版函数地址、常量和未验证边界仍保留，不把修复后的算法追认成原版策略。逐项实现与回归对应见 docs/REVIEW-FIXES.zh-Hans.md。

- 原版 make_request @0x1004aab44 的实际请求输出上限为8192；当前 HTTP 请求使用 `min(max(config.outputLimit, 1), 8192)`，并拒绝协议明确表示截断或未完成的响应。这是尊重用户预算的重建修复，8192原版常量未改。
- 原版管理器的安全扩展名列表保留历史含义；当前仅 DAT/BIN 标记 high，JSON/PLIST/Lottie/SVGA不允许末尾追加，媒体标记为有风险。隐写格式仍为既有标记、字段和CRC；提取额外强制完整性、原文摘要和大小，清单支持载体重命名/搬移的摘要匹配。载体原文备份、错误/取消回滚和扫描限额是重建安全扩展，不能证明所有媒体加载器兼容。
- 当前去注释保留token间隔及换行，Swift识别嵌套块注释、raw/multiline字符串，Objective-C采用非嵌套闭合；URL保护锚点避开原文已有文本。原版处理函数地址仍为0x100e52d48、0x100e7e7a4等，不宣称这些防损坏细节均已从原版恢复。
- 编译验证暂存前持久化原文、摘要、权限与事务索引，启动恢复被强制终止的暂存；外部修改冲突保留原文快照，在同会话也持续阻止修改并取消并发生成，显式恢复成功才解锁。事务持有者结束时明确解锁再关闭句柄，避免fork继承使锁延迟释放；活动事务及跨进程排他保持。ACP独立非阻塞输入、所属进程组TERM/KILL/回收、后台可取消转换均为重建实现。
- 继续进度由原文摘要及执行上下文校验持久候选，不保存API密钥；清空只删除对应项目检查点。Git范围采用排序后从0开始的闭区间，强制重扫实际绕过缓存；项目或Git基准变化后直接开始也刷新范围。Pod的PBX路径解析分组层级、虚拟组与SOURCE_ROOT后才应用实际移动表，保留无关同名组。恢复目录不参与代码切换。首次源码备份不覆盖，后续版本另存恢复快照。
- o200k_base词表保持不变，BPE改用邻接表与最小堆，维持相同rank及并列顺序并支持取消。短输入与朴素算法的对照、长片段性能实测属于本构建验证，不是原版运行差分。
