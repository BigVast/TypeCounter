## 安装

1. 下载 `TypeCounter.dmg`，打开后把 `TypeCounter.app` 拖进「应用程序」，不要直接从挂载目录运行（会导致辅助功能授权失效）。
2. 从 Finder 打开 `/Applications/TypeCounter.app`。
3. 系统设置 → 隐私与安全性 → 辅助功能，勾选 TypeCounter，回面板点「重新检测」。

## 权限失效时

```bash
tccutil reset Accessibility com.kyle.typecounter
```

然后完全退出并重开 App，重新授权一次。

## 自行编译

```bash
./build.sh
```

生成 `TypeCounter.app` 与 `TypeCounter.dmg`（需 macOS + Swift）。
