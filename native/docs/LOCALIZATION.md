# 本地化资源：真实复用与未覆盖范围

## 来源与产物

固定上游 `DuarteSantos8/openGym` commit `b6cfe2bbd3f099523ffbf2677438864e9a09a06f`：
- `frontend/src/locales/*.js`：UI字串，源key为英文。
- `frontend/src/exercise-names/*.js`：按真实动作ID索引的名称。
- `lib/i18n-core.js`：语言清单与de-CH派生规则（德语ß→ss）。

属于原仓库代码/文字资源，沿用项目AGPL及保留的LICENSE/NOTICE；不复制动作媒体或动画素材。没有调用外部翻译服务，也没有机器猜译新文案。

输出：
- `iOS/Resources/Localizable.xcstrings`：以当前原生中文**完整静态字串**为key，仅唯一精确匹配上游中文译文才反查英文源key，复用现存21语言译文。
- `iOS/Resources/ExerciseNames.json`：18个实际或派生语言包；16包各5,632名，de/de-CH各5,618名。不存在的语言/ID必须回退原英文名，不假造。
- `docs/localization-coverage.json`：逐条匹配、未匹配、歧义、来源Swift文件与语言包数量，供继续编辑。

## 当前覆盖，不是全翻译声明

扫描时共1,685个不同的中文静态字符串候选（含界面/辅助说明/一些错误文案），159个唯一精确匹配成功；28个中文词对应多个英文源key，因上下文不确定而拒绝猜选；1,498个原生新增或文字不同的候选未匹配，继续原中文。

Swift插值、运行时拼接、服务端文本与部分错误字符串不在本次静态提取覆盖内。SwiftUI `Text(String)`、自定义设置模型标题等动态String不会因为存在xcstrings而自动本地化，调用者需要明确`LocalizedStringKey`或Bundle查表；不要把159个资源key数当成实际运行翻译数量。

动作译名可按`backup.raw["lang"]`读取，定制动作仍应优先用户自己的名字。不改写训练ID、备份原始字段或用户命名。

## Xcode接入（未执行Apple编译）

把两个资源文件加入**App target**资源，不是仅加入OpenGymCore package；保持`ExerciseNames.json`这个文件名。Xcode应编译xcstrings为本地化资源；检查Target Membership/Copy Bundle Resources并在真机切换语言验证。

环境locale映射：`zh → zh-Hans`，`zh-TW → zh-Hant`，其余使用原上游标识（en,de,de-CH,es,fr,it,pt,pt-BR,pl,tr,ru,uk,ko,hi,bn,th,hu,sv,ar）。阿拉伯语还需明确设置SwiftUI布局方向并检验混合数字/英文名称，资源存在不等于RTL布局已验。

`ExerciseNames.json`读取示例契约：`[String: [String: String]]`，外层key沿用上游lang（zh、zh-TW而非Apple别名）。不支持或缺ID时返回英文目录名；资源缺失也不得崩溃。

## 重现与检查

- 重新从本地固定上游构建：`node scripts/localization-build.mjs /workspace/shared/opengym-upstream`
- 不需要上游即可验证交付资源：`node scripts/localization-check.mjs`

实际执行了JSON语法、schema、中文/英文回环、名称包数量和de-CH变换校验。未运行Xcode资源编译、Apple Bundle运行加载、真实界面语言切换或RTL视觉验收。未覆盖字串仍须进一步本地化，不将部分复用冒充完整语言等价。

最终集成：root Locale随偏好更新，ExerciseCatalogue保用户自定义名称优先并按language查真实译名；共享设置动态标题显式LocalizedStringKey。其它动态文本与新增中文仍有未覆盖，资源数不是实际视觉翻译验收数。
