# 核心测试

测试目标为 `RIMECoreTests`，使用 Swift Testing，按行为组织。运行命令见 [AGENTS.md](../AGENTS.md#build-test-and-package)。

| 目录 | 保留的行为 | 验证方法 |
|---|---|---|
| Input | Shift 状态、各布局/语言路由、宿主类型变化、文档切换重置、混合预输入、一次性提交和 Unicode 光标 | 注入时钟；真实 librime 最小方案；真实 UITextView 代理 |
| Layout | 行宽守恒、z/s 与 m/k 对齐、长回车文案、零权重、候选换行/首行对齐、字体缓存、深浅色对比 | 纯计算及真实字体测量 |
| Management | 本机管理邀请签名、端口/操作编号防篡改与双向身份证明 | 纯 CryptoKit/HMAC 校验 |
| Sync | HTTPS/路径边界、PROPFIND 条目状态、凭据保存/删除、下载失败、乐观上传与 404 建目录重试、文件筛选和复用导出重传 | 临时文件和可注入传输，不访问真实服务器 |
| Diagnostics | 持久句柄有界写入、UTF-8 截断、日志轮转、并发写入、旧控制器不能删除新会话标记 | 临时目录和并发写入 |
| Rendering | 输入键盘在两种主题下的内在尺寸 | UIHostingController.sizeThatFits |

`CompositionCommitTests` 使用进程级真实 librime，因此初始化和清理必须完整并持引擎锁。`TextViewProxy` 放在 `Tests/Input/Fixtures/`，仅模拟宿主代理，不复制生产提交逻辑。

UIKit 分享、系统键盘启用和 Liquid Glass 的视觉检查需要实际运行宿主。真实 WebDAV、自签真机和内存 footprint 仍需独立验证。
