// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/*
 * KicksClub — NFT 代幣門控 (Token-Gating) 與高淨值分眾服務
 *
 *  1. KicksPass  : 會員通行證 NFT (ERC-721)，分三級 Rookie / Pro / Legend，圖片與屬性全部存在鏈上。
 *  2. KicksDrop  : 限量實體球鞋預購。持有 Pass 才能在 VIP 時段搶先購買，等級越高越早；公開時段才開放一般人。
 *  3. KicksVote  : 會員投票決定下一雙鞋的配色／設計（權重 = 持有 Pass 等級），
 *                  量產後品牌把銷售分潤存入合約，投中「勝出方案」的會員依票重領取分潤。
 *
 *  門控完全在鏈上以「錢包是否持有 Pass」判斷，不需要任何姓名 / Email 等個資。
 *
 *  在 Remix 使用：把本檔貼到 contracts/KicksClub.sol → 編譯 (0.8.20 以上) →
 *  先部署 KicksPass，再把它的地址當建構子參數部署 KicksDrop 與 KicksVote。
 */

import {ERC721} from "@openzeppelin/contracts@5.1.0/token/ERC721/ERC721.sol";
import {ERC721Enumerable} from "@openzeppelin/contracts@5.1.0/token/ERC721/extensions/ERC721Enumerable.sol";
import {Ownable} from "@openzeppelin/contracts@5.1.0/access/Ownable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts@5.1.0/utils/ReentrancyGuard.sol";
import {Strings} from "@openzeppelin/contracts@5.1.0/utils/Strings.sol";
import {Base64} from "@openzeppelin/contracts@5.1.0/utils/Base64.sol";

/*//////////////////////////////////////////////////////////////
                            KicksPass
//////////////////////////////////////////////////////////////*/

contract KicksPass is ERC721Enumerable, Ownable, ReentrancyGuard {
    using Strings for uint256;

    uint8 public constant ROOKIE = 1;
    uint8 public constant PRO = 2;
    uint8 public constant LEGEND = 3;
    uint256 public constant MAX_SUPPLY = 1000;

    uint256 private _nextId = 1;

    /// 測試網展示用：任何錢包可免費自領一張 Rookie（每個地址限一次）
    bool public publicMintOpen = true;

    mapping(uint256 => uint8) public tierOf;
    mapping(uint256 => uint64) public mintedAt;
    mapping(address => bool) public hasPublicMinted;

    /// 付費販售：tier => 價格 (wei)、已售出數量、可售名額
    mapping(uint8 => uint256) public price;
    mapping(uint8 => uint256) public saleMinted;
    mapping(uint8 => uint256) public saleCap;

    event PassMinted(address indexed to, uint256 indexed tokenId, uint8 tier);
    event TierChanged(uint256 indexed tokenId, uint8 tier);
    event PriceChanged(uint8 indexed tier, uint256 price);

    constructor() ERC721("Kicks Club Pass", "KICKS") Ownable(msg.sender) {
        // 預設測試網價格；名額為可付費購買的上限（owner 空投不佔名額）
        price[PRO] = 0.01 ether;
        price[LEGEND] = 0.05 ether;
        saleCap[PRO] = 300;
        saleCap[LEGEND] = 100;
    }

    /*---------------------------- mint ----------------------------*/

    function publicMint() external returns (uint256) {
        require(publicMintOpen, "public mint closed");
        require(!hasPublicMinted[msg.sender], "already minted");
        hasPublicMinted[msg.sender] = true;
        return _mintPass(msg.sender, ROOKIE);
    }

    /// 付費購買 Pro / Legend。價格由品牌設定（0 = 暫不開賣），付款全額進合約，由 owner 提領。
    function buy(uint8 tier) external payable nonReentrant returns (uint256) {
        require(tier == PRO || tier == LEGEND, "tier not for sale");
        uint256 p = price[tier];
        require(p > 0, "not for sale");
        require(msg.value == p, "wrong payment");
        require(saleMinted[tier] < saleCap[tier], "tier sold out");
        saleMinted[tier] += 1;
        return _mintPass(msg.sender, tier);
    }

    function setPrice(uint8 tier, uint256 newPrice) external onlyOwner {
        require(tier == PRO || tier == LEGEND, "tier not for sale");
        price[tier] = newPrice;
        emit PriceChanged(tier, newPrice);
    }

    function withdraw(address payable to) external onlyOwner {
        (bool ok,) = to.call{value: address(this).balance}("");
        require(ok, "withdraw failed");
    }

    /// 品牌空投 / 發放給核心會員（不受付費名額限制）
    function ownerMint(address to, uint8 tier) external onlyOwner returns (uint256) {
        return _mintPass(to, tier);
    }

    function ownerMintBatch(address[] calldata to, uint8 tier) external onlyOwner {
        for (uint256 i = 0; i < to.length; i++) {
            _mintPass(to[i], tier);
        }
    }

    /// 品牌可把忠實會員升級（或調整）等級
    function setTier(uint256 tokenId, uint8 tier) external onlyOwner {
        _requireOwned(tokenId);
        require(tier >= ROOKIE && tier <= LEGEND, "bad tier");
        tierOf[tokenId] = tier;
        emit TierChanged(tokenId, tier);
    }

    function setPublicMintOpen(bool open) external onlyOwner {
        publicMintOpen = open;
    }

    function _mintPass(address to, uint8 tier) internal returns (uint256 id) {
        require(tier >= ROOKIE && tier <= LEGEND, "bad tier");
        require(totalSupply() < MAX_SUPPLY, "sold out");
        id = _nextId++;
        tierOf[id] = tier;
        mintedAt[id] = uint64(block.timestamp);
        _safeMint(to, id);
        emit PassMinted(to, id, tier);
    }

    /*------------------------- gating views -------------------------*/

    /// 該錢包持有的最高等級（0 = 沒有 Pass）
    function highestTier(address account) public view returns (uint8 best) {
        uint256 n = balanceOf(account);
        for (uint256 i = 0; i < n; i++) {
            uint8 t = tierOf[tokenOfOwnerByIndex(account, i)];
            if (t > best) best = t;
        }
    }

    /// 門控判斷：是否持有至少 minTier 等級的 Pass
    function isHolder(address account, uint8 minTier) external view returns (bool) {
        uint8 best = highestTier(account);
        return best > 0 && best >= minTier;
    }

    /// 列出錢包持有的所有 tokenId 與等級（給前端使用）
    function passesOf(address account)
        external
        view
        returns (uint256[] memory ids, uint8[] memory tiers)
    {
        uint256 n = balanceOf(account);
        ids = new uint256[](n);
        tiers = new uint8[](n);
        for (uint256 i = 0; i < n; i++) {
            ids[i] = tokenOfOwnerByIndex(account, i);
            tiers[i] = tierOf[ids[i]];
        }
    }

    /*---------------------------- metadata ----------------------------*/

    function tierName(uint8 tier) public pure returns (string memory) {
        if (tier == LEGEND) return "Legend";
        if (tier == PRO) return "Pro";
        return "Rookie";
    }

    function _tierColor(uint8 tier) internal pure returns (string memory) {
        if (tier == LEGEND) return "#f5b301";
        if (tier == PRO) return "#8b5cf6";
        return "#22c55e";
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        _requireOwned(tokenId);
        uint8 tier = tierOf[tokenId];
        string memory name_ = tierName(tier);
        string memory color = _tierColor(tier);

        string memory shoe = string.concat(
            '<circle cx="200" cy="200" r="150" fill="', color, '" opacity="0.18"/>',
            '<path d="M60 250 L60 210 Q60 190 85 185 L130 175 Q150 130 190 150 L215 175 Q290 185 335 215 Q350 225 345 250 Z" fill="',
            color,
            '"/>'
        );
        string memory sole = string.concat(
            '<rect x="55" y="250" width="295" height="18" rx="9" fill="#f5f5f5"/>',
            '<path d="M140 190 L220 205 M150 210 L235 222" stroke="#0b0b0f" stroke-width="6" stroke-linecap="round"/>'
        );
        string memory label = string.concat(
            '<text x="200" y="325" text-anchor="middle" font-family="monospace" font-size="22" fill="#ffffff">',
            name_,
            " #",
            tokenId.toString(),
            "</text>"
        );
        string memory svg = string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 400 400"><rect width="400" height="400" fill="#0b0b0f"/>',
            shoe,
            sole,
            label,
            "</svg>"
        );

        string memory json = string.concat(
            '{"name":"Kicks Pass #', tokenId.toString(),
            '","description":"Kicks Club membership pass. Holding this NFT unlocks token-gated drops, votes and perks.",',
            '"attributes":[{"trait_type":"Tier","value":"', name_, '"}],',
            '"image":"data:image/svg+xml;base64,', Base64.encode(bytes(svg)), '"}'
        );
        return string.concat("data:application/json;base64,", Base64.encode(bytes(json)));
    }

    /*------------------- required overrides (OZ v5) -------------------*/

    function _update(address to, uint256 tokenId, address auth)
        internal
        override
        returns (address)
    {
        return super._update(to, tokenId, auth);
    }

    function _increaseBalance(address account, uint128 value) internal override {
        super._increaseBalance(account, value);
    }

    function supportsInterface(bytes4 interfaceId)
        public
        view
        override
        returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}

/*//////////////////////////////////////////////////////////////
                            KicksDrop
//////////////////////////////////////////////////////////////*/

/// 限量實體球鞋預購：持有 Pass 的會員依等級錯開搶先購買。
/// Legend 在 vipStart 開始，Pro 晚 stagger 秒，Rookie 晚 2*stagger 秒；
/// publicStart 之後沒有 Pass 的人也能買（設為 0 = 永遠只有會員能買 → 「隱藏版賣場」）。
contract KicksDrop is Ownable, ReentrancyGuard {
    KicksPass public immutable pass;

    struct Drop {
        string name;
        uint256 price; // wei / 雙
        uint32 supply;
        uint32 sold;
        uint8 minTier; // 最低等級 (1~3)。0 = 不要求（純公開商品）
        uint8 maxPerWallet;
        uint64 vipStart;
        uint64 stagger;
        uint64 publicStart; // 0 = 不對大眾開放
        bool active;
    }

    Drop[] private _drops;
    uint256 public orderCount;
    mapping(uint256 => mapping(address => uint32)) public bought; // dropId => buyer => qty

    event DropCreated(uint256 indexed dropId, string name, uint256 price, uint32 supply);
    event DropActive(uint256 indexed dropId, bool active);
    /// 實體出貨由品牌後台依 orderId 與買家聯繫（尺寸/地址不上鏈）
    event Preordered(uint256 indexed dropId, uint256 indexed orderId, address indexed buyer, uint32 qty, uint256 paid);

    constructor(address passAddress) Ownable(msg.sender) {
        pass = KicksPass(passAddress);
    }

    struct DropInit {
        string name;
        uint256 price;
        uint32 supply;
        uint8 minTier;
        uint8 maxPerWallet;
        uint64 vipStart;
        uint64 stagger;
        uint64 publicStart;
    }

    function createDrop(DropInit calldata init) external onlyOwner returns (uint256 id) {
        require(init.supply > 0 && init.maxPerWallet > 0, "bad params");
        require(init.minTier <= 3, "bad tier");
        require(init.publicStart == 0 || init.publicStart > init.vipStart, "bad public start");
        id = _drops.length;
        Drop storage d = _drops.push();
        d.name = init.name;
        d.price = init.price;
        d.supply = init.supply;
        d.minTier = init.minTier;
        d.maxPerWallet = init.maxPerWallet;
        d.vipStart = init.vipStart;
        d.stagger = init.stagger;
        d.publicStart = init.publicStart;
        d.active = true;
        emit DropCreated(id, init.name, init.price, init.supply);
    }

    function setActive(uint256 id, bool active) external onlyOwner {
        require(id < _drops.length, "no drop");
        _drops[id].active = active;
        emit DropActive(id, active);
    }

    function dropCount() external view returns (uint256) {
        return _drops.length;
    }

    function getDrop(uint256 id) external view returns (Drop memory) {
        require(id < _drops.length, "no drop");
        return _drops[id];
    }

    /// 這個錢包最早可以在什麼時間購買（type(uint64).max = 永遠不行）
    function startTimeFor(uint256 id, address user) public view returns (uint64) {
        Drop storage d = _drops[id];
        uint8 tier = pass.highestTier(user);
        if (tier > 0 && tier >= d.minTier) {
            return d.vipStart + uint64(3 - tier) * d.stagger;
        }
        if (d.minTier == 0) return d.vipStart;
        if (d.publicStart == 0) return type(uint64).max;
        return d.publicStart;
    }

    function canBuyNow(uint256 id, address user) external view returns (bool) {
        if (id >= _drops.length) return false;
        Drop storage d = _drops[id];
        return d.active && d.sold < d.supply && block.timestamp >= startTimeFor(id, user);
    }

    function preorder(uint256 id, uint32 qty) external payable nonReentrant returns (uint256 orderId) {
        require(id < _drops.length, "no drop");
        Drop storage d = _drops[id];
        require(d.active, "drop closed");
        require(qty > 0, "qty = 0");
        require(block.timestamp >= startTimeFor(id, msg.sender), "not open to you yet");
        require(d.sold + qty <= d.supply, "sold out");
        require(bought[id][msg.sender] + qty <= d.maxPerWallet, "wallet limit");
        require(msg.value == d.price * qty, "wrong payment");

        d.sold += qty;
        bought[id][msg.sender] += qty;
        orderId = ++orderCount;
        emit Preordered(id, orderId, msg.sender, qty, msg.value);
    }

    function withdraw(address payable to) external onlyOwner {
        (bool ok,) = to.call{value: address(this).balance}("");
        require(ok, "withdraw failed");
    }
}

/*//////////////////////////////////////////////////////////////
                            KicksVote
//////////////////////////////////////////////////////////////*/

/// 設計 / 配色投票 + 量產後銷售分潤
/// - 票權 = 該 tokenId 的等級 (1~3)；每個 tokenId 每案只能投一次
/// - 只有「提案建立當下就已持有（鑄造時間 <= 快照）」的 Pass 才算票，避免臨時買 Pass 灌票
/// - 結算後品牌存入分潤；投給勝出方案的會員依票重比例領取
contract KicksVote is Ownable, ReentrancyGuard {
    KicksPass public immutable pass;

    struct Proposal {
        string title;
        uint64 snapshot;
        uint64 start;
        uint64 end;
        uint8 optionCount;
        bool finalized;
        uint8 winner;
        uint256 pool; // 累計存入的分潤 (wei)
    }

    Proposal[] private _proposals;
    mapping(uint256 => string[]) private _options;
    mapping(uint256 => mapping(uint8 => uint256)) public tally; // proposal => option => 票數
    mapping(uint256 => mapping(uint256 => bool)) public tokenVoted; // proposal => tokenId => 已投
    mapping(uint256 => mapping(uint8 => mapping(address => uint256))) public weightOf; // proposal => option => voter => 票權
    mapping(uint256 => mapping(address => uint256)) public claimed;

    event ProposalCreated(uint256 indexed id, string title, uint64 start, uint64 end);
    event Voted(uint256 indexed id, address indexed voter, uint8 option, uint256 weight);
    event Finalized(uint256 indexed id, uint8 winner, uint256 winnerWeight);
    event RevenueDeposited(uint256 indexed id, uint256 amount);
    event RevenueClaimed(uint256 indexed id, address indexed voter, uint256 amount);

    constructor(address passAddress) Ownable(msg.sender) {
        pass = KicksPass(passAddress);
    }

    /// startTime 傳 0 = 立即開始
    function createProposal(
        string calldata title,
        string[] calldata options,
        uint64 startTime,
        uint64 endTime
    ) external onlyOwner returns (uint256 id) {
        require(options.length >= 2 && options.length <= 8, "2-8 options");
        if (startTime == 0) startTime = uint64(block.timestamp);
        require(endTime > startTime, "bad window");

        id = _proposals.length;
        Proposal storage p = _proposals.push();
        p.title = title;
        p.snapshot = uint64(block.timestamp);
        p.start = startTime;
        p.end = endTime;
        p.optionCount = uint8(options.length);
        for (uint256 i = 0; i < options.length; i++) {
            _options[id].push(options[i]);
        }
        emit ProposalCreated(id, title, startTime, endTime);
    }

    function proposalCount() external view returns (uint256) {
        return _proposals.length;
    }

    function getProposal(uint256 id) external view returns (Proposal memory) {
        require(id < _proposals.length, "no proposal");
        return _proposals[id];
    }

    function getOptions(uint256 id) external view returns (string[] memory) {
        require(id < _proposals.length, "no proposal");
        return _options[id];
    }

    function getTallies(uint256 id) external view returns (uint256[] memory out) {
        require(id < _proposals.length, "no proposal");
        out = new uint256[](_proposals[id].optionCount);
        for (uint8 i = 0; i < out.length; i++) {
            out[i] = tally[id][i];
        }
    }

    /// 用一批 tokenId 投票。呼叫者必須是這些 Pass 的持有者。
    function vote(uint256 id, uint8 option, uint256[] calldata tokenIds) external {
        require(id < _proposals.length, "no proposal");
        Proposal storage p = _proposals[id];
        require(block.timestamp >= p.start && block.timestamp < p.end, "voting closed");
        require(option < p.optionCount, "bad option");

        uint256 w;
        for (uint256 i = 0; i < tokenIds.length; i++) {
            uint256 t = tokenIds[i];
            require(pass.ownerOf(t) == msg.sender, "not your pass");
            require(!tokenVoted[id][t], "pass already voted");
            require(pass.mintedAt(t) <= p.snapshot, "pass minted after snapshot");
            tokenVoted[id][t] = true;
            w += pass.tierOf(t);
        }
        require(w > 0, "no voting power");

        tally[id][option] += w;
        weightOf[id][option][msg.sender] += w;
        emit Voted(id, msg.sender, option, w);
    }

    /// 投票結束後結算，任何人都能呼叫。同票取編號較小者。
    function finalize(uint256 id) external {
        require(id < _proposals.length, "no proposal");
        Proposal storage p = _proposals[id];
        require(block.timestamp >= p.end, "not ended");
        require(!p.finalized, "already finalized");

        uint8 best;
        uint256 bestVotes;
        for (uint8 i = 0; i < p.optionCount; i++) {
            if (tally[id][i] > bestVotes) {
                bestVotes = tally[id][i];
                best = i;
            }
        }
        require(bestVotes > 0, "no votes");
        p.finalized = true;
        p.winner = best;
        emit Finalized(id, best, bestVotes);
    }

    /// 量產開賣後，品牌把分潤存入（可分多次）
    function depositRevenue(uint256 id) external payable onlyOwner {
        require(id < _proposals.length, "no proposal");
        Proposal storage p = _proposals[id];
        require(p.finalized, "not finalized");
        require(msg.value > 0, "no value");
        p.pool += msg.value;
        emit RevenueDeposited(id, msg.value);
    }

    function claimable(uint256 id, address user) public view returns (uint256) {
        Proposal storage p = _proposals[id];
        if (!p.finalized) return 0;
        uint256 w = weightOf[id][p.winner][user];
        if (w == 0) return 0;
        uint256 entitled = (p.pool * w) / tally[id][p.winner];
        return entitled - claimed[id][user];
    }

    function claim(uint256 id) external nonReentrant {
        require(id < _proposals.length, "no proposal");
        uint256 amount = claimable(id, msg.sender);
        require(amount > 0, "nothing to claim");
        claimed[id][msg.sender] += amount;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "transfer failed");
        emit RevenueClaimed(id, msg.sender, amount);
    }
}
