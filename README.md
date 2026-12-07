# Kicks Club — NFT 代幣門控（Sepolia）

靈感來自 Nike .SWOOSH 的做法（品牌與商標皆為示意，名稱已改為中性的 Kicks Club）。

| 檔案 | 用途 |
|---|---|
| `contracts/KicksClub.sol` | 3 個合約：`KicksPass`（會員 NFT）、`KicksDrop`（會員優先預購 / 隱藏賣場）、`KicksVote`（設計投票 + 銷售分潤） |
| `frontend/index.html` | 單檔網頁：連錢包 → 自動偵測 Pass 等級 → 開啟隱藏賣場 / 投票 / VIP 客服 / 休息室入場券 / 店員驗證 / 品牌後台 |

## 已部署的合約（Sepolia 測試網）

| 合約 | 地址 |
|---|---|
| KicksPass（會員 NFT，含 Pro/Legend 付費購買） | `0xBfF71dD645e20FBd78cd8CDDBa881B2137C9a9c7` |
| KicksDrop（會員優先預購 / 隱藏賣場） | `0x4641408Dd19f93407E5fc4544bfA46aFa96661c0` |
| KicksVote（設計投票 / 分潤） | `0xCB5c1d9A46A4829C33398D3ef4Ed10545D405906` |

`frontend/index.html` 已預設這三個地址。取得 Pass：Rookie 免費自領（每地址一次）；Pro 0.01 ETH（上限 300）、Legend 0.05 ETH（上限 100）可在網頁「購買會員等級」直接購買，價格可由 owner 調整。

## 一、在 Remix 部署合約（Sepolia）

1. 準備：MetaMask 切到 **Sepolia**，錢包裡要有一點測試 ETH（Sepolia faucet 領取）。
2. 開 <https://app.remix.live/>（或 remix.ethereum.org），在 File Explorer 新增 `contracts/KicksClub.sol`，貼上本專案同名檔案內容。
3. **Solidity Compiler**：選 0.8.20 以上（建議 0.8.28），EVM version 用預設，按 Compile。OpenZeppelin 會由 import 自動抓取。
4. **Deploy & Run**：Environment 選 **Injected Provider – MetaMask**（確認顯示 Sepolia 11155111）。
5. 依序部署：
   1. 合約選 `KicksPass` → Deploy（無參數）→ 複製地址。
   2. 合約選 `KicksDrop` → 建構子貼 KicksPass 地址 → Deploy。
   3. 合約選 `KicksVote` → 建構子貼 KicksPass 地址 → Deploy。
6. 部署者錢包自動成為三個合約的 owner（品牌方）。

## 二、開網頁

- 直接雙擊 `frontend/index.html` 即可（MetaMask 在 `file://` 需於擴充功能設定開啟「允許存取檔案網址」）；
  或在資料夾執行 `python -m http.server 8000` 後開 `http://localhost:8000/frontend/`。
- 上方貼入三個合約地址 → 儲存。連接錢包後切到「品牌後台」（只有 owner 看得到）。
- 沒有錢包也能用「檢視任一地址」只讀模式查看該地址的等級與可進入的專區。

## 三、Demo 流程

1. 點「免費領取 Rookie Pass」（每個地址一次）；用後台 `發放 Pass` 發 Pro / Legend 給其他地址。
2. 後台建立商品：最低等級 1、「大眾開放時間」留空 → 沒有 Pass 的人在賣場完全看不到它（隱藏賣場）。
   填了大眾時間 → 會員先買，之後大眾也能買。Legend → Pro → Rookie 依間隔錯開開搶。
3. 後台建立投票提案；會員用 Pass 投票（票權 = 等級 1/2/3；每張 Pass 每案一票；提案建立後才取得的 Pass 不算票）。
4. 投票結束 → 按「結算」→ 品牌在後台「存入銷售分潤」→ 投給勝出方案的會員在投票頁「領取分潤」。
5. 客服 / 休息室：持有 Pro 以上者簽名產生憑證 → 店員在「店員驗證」貼上，系統還原簽名者並查鏈上等級。

## 四、設計說明與限制（請知悉）

- **零個資**：門控只依賴「地址持有哪張 NFT」；客服與入場券用錢包簽名證明控制權，沒有帳號、Email、姓名。
- **前端門控只是介面層**：網頁隱藏的內容仍可被懂技術的人從鏈上讀到。真正需要保密的內容（機密連結、客服系統）請放在伺服器，由伺服器驗證簽名 + 查 `highestTier` 後才回傳。合約層的門控（預購時段、投票、分潤）則是強制的。
- 實體商品的尺寸 / 地址不上鏈，只有 `Preordered` 事件與 `orderId`，出貨由品牌後台線下處理。
- 分潤採「勝出方案的投票者按票權比例」；Pass 轉手後新持有人不會繼承已投的票或已累積的分潤。
- 這是測試網示範，未經第三方稽核，**不要用於主網或真錢**。
