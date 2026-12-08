# 依赖与数据

按各上游项目的稳定发行版选取依赖。没有稳定标签的插件固定到已验证的提交。源码提交、源码压缩包校验和及二进制哈希见 [Frameworks/versions.json](../Frameworks/versions.json)。

重新构建时，在 librime 检出目录下按清单放置各依赖及插件，再将 Boost 和 Lua 的官方源码压缩包放入 `deps/`。脚本应用 `scripts/patches/` 中的固定构建补丁。

```sh
RIME_ROOT=/path/to/librime ./scripts/build-librime.sh
./scripts/verify-dependencies.sh --binaries
```

引擎脚本在独立目录构建 arm64 设备和模拟器切片，全部封装后才登记哈希。词库在首次使用时由 RIME for iOS 经用户触发下载并部署。增强词库首次准备时读取上游默认分支最新提交，单次部署始终使用同一提交。基础 Rime 下载清单和固定提交应同步更新。OpenCC 转换资源与引擎库使用同一发行版。词库源文件的来源见 [AGENTS.md](../AGENTS.md#engine-and-data-invariants)。
