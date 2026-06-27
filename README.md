# Speedtest Node Finder

一個用來查詢 Speedtest.net 測速節點 ID 的 PowerShell 小工具。

它可以用交互式終端頁面搜尋節點，也可以用命令列直接輸出「節點名 + ID」對應關係，方便後續執行：

```powershell
speedtest -s <ID>
```

## 文件

- `speedtest-node-finder.ps1`：主程式。
- `Start.cmd`：Windows 一鍵啟動交互界面。
- `README.md`：使用文檔。

## 快速開始

在 PowerShell 裏執行：

```powershell
cd D:\chat\speedtest-node-finder
.\speedtest-node-finder.ps1
```

也可以雙擊或執行：

```cmd
D:\chat\speedtest-node-finder\Start.cmd
```

預設會進入交互式終端頁面。

## 交互界面命令

打開後可以直接輸入關鍵字，例如：

```text
Tokyo
Hong Kong
JP
```

可用命令：

```text
/關鍵字        直接搜尋，例如 /Tokyo
s             輸入搜尋關鍵字
c             設定國家或國家碼，例如 JP / Japan / HK
t             設定城市，例如 Tokyo / Hong Kong
n             下一頁
p             上一頁
數字          查看該序號節點詳情
copy 數字      複製 speedtest -s ID 命令
run 數字       直接用該節點執行 speedtest
r             刷新目前查詢
clear         清空條件，回到附近節點
q             退出
```

## 命令列查詢

查東京節點：

```powershell
.\speedtest-node-finder.ps1 -Keyword Tokyo -Limit 20
```

查日本東京節點：

```powershell
.\speedtest-node-finder.ps1 -Country JP -City Tokyo -Limit 20
```

查香港節點：

```powershell
.\speedtest-node-finder.ps1 -Keyword "Hong Kong" -Limit 20
```

列出附近節點：

```powershell
.\speedtest-node-finder.ps1 -Nearby -Limit 10
```

顯示所有匹配項：

```powershell
.\speedtest-node-finder.ps1 -Keyword Tokyo -Limit 0
```

輸出格式範例：

```text
Contabo - Tokyo, Japan (JP) | ID=56935
fdcservers.net - Tokyo, Japan (JP) | ID=28910
Rakuten Mobile, Inc - Tokyo, Japan (JP) | ID=24333
```

拿到 ID 後執行：

```powershell
speedtest -s 56935
```

## JSON / CSV

JSON：

```powershell
.\speedtest-node-finder.ps1 -Keyword Tokyo -Json
```

CSV：

```powershell
.\speedtest-node-finder.ps1 -Keyword "Hong Kong" -Csv
```

輸出欄位：

```text
Node, ID, Sponsor, City, Country, CountryCode, Host, Command
```

## 參數

| 參數 | 說明 |
| --- | --- |
| `-Keyword` / `-q` | 搜尋節點名、營運商、城市、國家、Host。 |
| `-Country` / `-cc` | 篩選國家或國家碼，例如 `JP`、`Japan`。 |
| `-City` | 篩選城市，例如 `Tokyo`。 |
| `-Limit` | 限制輸出數量；`0` 表示全部。 |
| `-PageSize` | 交互界面每頁顯示數量，預設 `15`。 |
| `-Interactive` | 強制進入交互界面。 |
| `-Nearby` | 不搜尋，列出 Speedtest 返回的附近節點。 |
| `-Refresh` | 刷新附近節點快取。 |
| `-NoCache` | 不讀寫附近節點快取。 |
| `-Json` | 以 JSON 輸出。 |
| `-Csv` | 以 CSV 輸出。 |

## 快取

附近節點列表會快取 24 小時，位置通常是：

```text
%LOCALAPPDATA%\SpeedtestNodeFinder\nearby-servers.xml
```

搜尋模式使用 Speedtest 的線上搜尋 API，會即時查詢。

## 注意事項

- 需要能連線到 `speedtest.net`。
- `run 數字` 需要系統已安裝 Ookla Speedtest CLI，並且 `speedtest` 命令在 PATH 裏。
- 如果 PowerShell 阻止直接執行 `.ps1`，可以使用 `Start.cmd`，它會以 `ExecutionPolicy Bypass` 啟動。
