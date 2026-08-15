# DiskScope

一款使用 SwiftUI 编写的原生 macOS 文件夹空间分析工具。

## 功能

- 选择任意文件夹并异步汇总所有子文件夹的占用空间
- 按文件夹大小、名称或包含文件数量排序
- 双击逐层进入文件夹，支持面包屑导航和全局文件夹搜索
- 默认只显示当前层级的子文件夹，避免一次渲染海量文件
- 可按需显示当前层文件，并可在 Finder 中定位
- 文件夹名称可直接进入，选中后也可通过“打开”按钮进入
- 点击侧栏“文件夹”“全部文件”或文件类型进行筛选，当前筛选会高亮显示
- 文件列表分批加载以保持流畅，文件夹支持双击、箭头按钮和“打开”按钮进入
- 支持 OpenAI、Anthropic Claude、Google Gemini、DeepSeek、OpenRouter 和通用 OpenAI 兼容接口
- 可通过服务商接口获取可用模型列表，也可手动填写模型 ID
- 使用自带 API Key 分析所选文件或文件夹的用途与清理风险
- API Key 保存在 macOS 钥匙串；文件夹只发送结构摘要，文本内容最多发送 64 KB
- 显示占用比例、隐藏项目、扫描进度和无权限项目数量
- 扫描过程只读，不会移动或删除文件
- 汇总、索引、筛选和排序均在后台执行，搜索输入带防抖，适合大型目录

## 运行

在 Xcode 中打开 `Package.swift`，选择 `DiskScope` scheme 后运行。

也可以生成独立的 `.app`：

```bash
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open dist/DiskScope.app
```

要求 macOS 14 或更高版本、Xcode 15 或更高版本。

OpenAI 使用 Responses API；其他服务商使用各自的原生接口或 Chat Completions 兼容接口。API 调用会产生相应账户费用。
