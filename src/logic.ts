import { categories, categoryMap } from "./data";
import type {
  AppSettings,
  BuildingView,
  CategoryId,
  CategoryStats,
  CitySnapshot,
  CityState,
  ParsedReceipt,
  ReceiptItem,
  ReceiptRecord,
} from "./types";

export const yenFormatter = new Intl.NumberFormat("ja-JP", {
  style: "currency",
  currency: "JPY",
  maximumFractionDigits: 0,
});

export function formatYen(value: number): string {
  return yenFormatter.format(Math.round(value || 0));
}

export function uid(prefix = "id"): string {
  if (typeof crypto !== "undefined" && "randomUUID" in crypto) {
    return `${prefix}-${crypto.randomUUID()}`;
  }
  return `${prefix}-${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;
}

export function normalizeDigits(text: string): string {
  return text.replace(/[０-９]/g, (char) => String.fromCharCode(char.charCodeAt(0) - 0xfee0));
}

export function todayInputValue(date = new Date()): string {
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

export function timeInputValue(date = new Date()): string {
  return `${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

export function toDateTimeInput(date = new Date()): string {
  return `${todayInputValue(date)}T${timeInputValue(date)}:00`;
}

export function monthKey(dateLike: string | Date): string {
  const date = typeof dateLike === "string" ? new Date(dateLike) : dateLike;
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}`;
}

export function dateLabel(dateLike: string | Date): string {
  const date = typeof dateLike === "string" ? new Date(dateLike) : dateLike;
  return `${date.getFullYear()}年${date.getMonth() + 1}月${date.getDate()}日`;
}

export function shortDateLabel(dateLike: string | Date): string {
  const date = typeof dateLike === "string" ? new Date(dateLike) : dateLike;
  return `${date.getMonth() + 1}/${date.getDate()}`;
}

export function isSameLocalDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}

export function isSameLocalMonth(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth();
}

export function parseReceiptText(rawText: string): ParsedReceipt {
  const text = normalizeDigits(rawText);
  const lines = text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);

  const dateMatch = text.match(/(20\d{2})\s*[年\/.\-]\s*(\d{1,2})\s*(?:月|[\/.\-])\s*(\d{1,2})/);
  const timeMatch = text.match(/(\d{1,2})\s*:\s*(\d{2})/);
  const paymentMethod = inferPaymentMethod(text);
  const storeName = inferStoreName(lines);
  const items = inferItems(lines);
  const totalAmount = inferTotalAmount(text, items);
  const taxAmount = inferTaxAmount(text);
  const categoryId = inferCategory(storeName, items);

  return {
    storeName,
    date: dateMatch ? `${dateMatch[1]}-${pad(Number(dateMatch[2]))}-${pad(Number(dateMatch[3]))}` : todayInputValue(),
    time: timeMatch ? `${pad(Number(timeMatch[1]))}:${pad(Number(timeMatch[2]))}` : timeInputValue(),
    totalAmount,
    taxAmount,
    paymentMethod,
    items,
    categoryId,
  };
}

export function inferCategory(storeName: string, items: ReceiptItem[] = [], memo = ""): CategoryId {
  const haystack = normalizeDigits(`${storeName} ${memo} ${items.map((item) => item.name).join(" ")}`).toLowerCase();
  const scores = categories.map((category) => {
    const score = category.keywords.reduce((total, keyword) => {
      return haystack.includes(keyword.toLowerCase()) ? total + 1 : total;
    }, 0);
    return { categoryId: category.id, score };
  });

  const winner = scores.sort((a, b) => b.score - a.score)[0];
  return winner && winner.score > 0 ? winner.categoryId : "other";
}

export function deriveCityState(receipts: ReceiptRecord[], settings: AppSettings, baseDate = new Date()): CityState {
  const currentMonth = monthKey(baseDate);
  const monthReceipts = receipts.filter((receipt) => monthKey(receipt.purchasedAt) === currentMonth);
  const todayReceipts = monthReceipts.filter((receipt) => isSameLocalDay(new Date(receipt.purchasedAt), baseDate));
  const weekStart = startOfWeek(baseDate);
  const weekReceipts = monthReceipts.filter((receipt) => new Date(receipt.purchasedAt) >= weekStart);
  const categoryStats = makeCategoryStats(monthReceipts);
  const buildings = makeBuildings(categoryStats);
  const totalAmount = sum(monthReceipts.map((receipt) => receipt.totalAmount));
  const freeActionCount = monthReceipts.filter((receipt) => receipt.sourceType === "free").length;
  const budgetRatio = settings.monthlyBudget > 0 ? totalAmount / settings.monthlyBudget : 0;
  const budgetRemaining = Math.max(settings.monthlyBudget - totalAmount, 0);
  const budgetMood = budgetRatio > 1 ? "busy" : budgetRatio > 0.82 ? "balanced" : "orderly";
  const streakDays = calculateStreak(receipts, baseDate);
  const uniqueCategories = new Set(categoryStats.map((stat) => stat.categoryId)).size;
  const balance = calculateBalanceScore(categoryStats);
  const cityType = determineCityType(categoryStats, balance);
  const title = determineTitle(categoryStats, budgetRatio, streakDays, balance);
  const level = Math.max(1, Math.min(50, 1 + Math.floor(monthReceipts.length / 2) + uniqueCategories + Math.floor(balance * 4)));
  const population = 24 + monthReceipts.length * 3 + uniqueCategories * 8 + streakDays * 5 + freeActionCount * 4;
  const unlockedAreas = [...new Set(categoryStats.map((stat) => categoryMap[stat.categoryId].area))];
  const badges = determineBadges(categoryStats, budgetRatio, streakDays, balance);
  const residentComment = makeResidentComment(categoryStats, budgetMood, streakDays);
  const monthlySummary = makeMonthlySummary(cityType, categoryStats, budgetMood, freeActionCount);

  return {
    monthKey: currentMonth,
    totalAmount,
    todayAmount: sum(todayReceipts.map((receipt) => receipt.totalAmount)),
    weeklyAmount: sum(weekReceipts.map((receipt) => receipt.totalAmount)),
    receiptCount: monthReceipts.length,
    freeActionCount,
    categoryStats,
    buildings,
    cityType,
    title,
    level,
    population,
    budgetRemaining,
    budgetRatio,
    budgetMood,
    streakDays,
    residentComment,
    monthlySummary,
    unlockedAreas,
    badges,
  };
}

export function makeSnapshots(receipts: ReceiptRecord[], settings: AppSettings): CitySnapshot[] {
  const keys = [...new Set(receipts.map((receipt) => monthKey(receipt.purchasedAt)))].sort().reverse();
  return keys.map((key) => {
    const [year, month] = key.split("-").map(Number);
    const state = deriveCityState(receipts, settings, new Date(year, month - 1, 15, 12));
    const top = state.categoryStats[0];
    return {
      id: `snapshot-${key}`,
      year,
      month,
      monthKey: key,
      cityType: state.cityType,
      totalAmount: state.totalAmount,
      topArea: top ? categoryMap[top.categoryId].area : "中央広場",
      summaryText: state.monthlySummary,
      buildings: state.buildings,
    };
  });
}

export function receiptsForPeriod(receipts: ReceiptRecord[], period: "today" | "week" | "month" | "year", baseDate = new Date()): ReceiptRecord[] {
  return receipts.filter((receipt) => {
    const date = new Date(receipt.purchasedAt);
    if (period === "today") return isSameLocalDay(date, baseDate);
    if (period === "week") return date >= startOfWeek(baseDate) && date <= endOfDay(baseDate);
    if (period === "month") return isSameLocalMonth(date, baseDate);
    return date.getFullYear() === baseDate.getFullYear();
  });
}

export function makeCategoryStats(receipts: ReceiptRecord[]): CategoryStats[] {
  const stats = new Map<CategoryId, CategoryStats>();

  for (const receipt of receipts) {
    const current = stats.get(receipt.categoryId) ?? {
      categoryId: receipt.categoryId,
      total: 0,
      count: 0,
      itemCount: 0,
      firstDate: receipt.purchasedAt,
      lastDate: receipt.purchasedAt,
      freeCount: 0,
    };

    current.total += receipt.totalAmount;
    current.count += 1;
    current.itemCount += receipt.items.length;
    current.freeCount += receipt.sourceType === "free" ? 1 : 0;
    current.firstDate = new Date(receipt.purchasedAt) < new Date(current.firstDate) ? receipt.purchasedAt : current.firstDate;
    current.lastDate = new Date(receipt.purchasedAt) > new Date(current.lastDate) ? receipt.purchasedAt : current.lastDate;
    stats.set(receipt.categoryId, current);
  }

  return [...stats.values()].sort((a, b) => b.total - a.total || b.count - a.count);
}

export function makeBuildings(stats: CategoryStats[]): BuildingView[] {
  return stats.map((stat) => {
    const category = categoryMap[stat.categoryId];
    const level = buildingLevel(stat);
    const name = category.buildingNames[Math.min(level - 1, category.buildingNames.length - 1)];
    const drift = (stat.count % 3) - 1;
    return {
      id: `building-${stat.categoryId}`,
      categoryId: stat.categoryId,
      name,
      level,
      x: category.x + drift * 0.35,
      y: category.y + (stat.count % 2 ? 0.25 : -0.15),
      relatedAmount: stat.total,
      relatedCount: stat.count,
      relatedItemCount: stat.itemCount,
      firstDate: stat.firstDate,
      latestDate: stat.lastDate,
      buildingType: level >= 5 ? "ランドマーク" : level >= 3 ? "中型施設" : "小型施設",
    };
  });
}

export function makeDailyTotals(receipts: ReceiptRecord[], baseDate = new Date()): Map<number, { amount: number; count: number; categories: CategoryId[] }> {
  const month = baseDate.getMonth();
  const year = baseDate.getFullYear();
  const map = new Map<number, { amount: number; count: number; categories: CategoryId[] }>();

  for (const receipt of receipts) {
    const date = new Date(receipt.purchasedAt);
    if (date.getFullYear() !== year || date.getMonth() !== month) continue;
    const day = date.getDate();
    const current = map.get(day) ?? { amount: 0, count: 0, categories: [] };
    current.amount += receipt.totalAmount;
    current.count += 1;
    if (!current.categories.includes(receipt.categoryId)) current.categories.push(receipt.categoryId);
    map.set(day, current);
  }

  return map;
}

export function makeShareText(city: CityState, settings: AppSettings): string {
  return `${settings.cityName} / ${city.cityType}\n街レベル ${city.level}、住民 ${city.population}人\n${city.monthlySummary}`;
}

export function drawCityImage(city: CityState, settings: AppSettings): string {
  const canvas = document.createElement("canvas");
  canvas.width = 1200;
  canvas.height = 780;
  const ctx = canvas.getContext("2d");
  if (!ctx) return "";

  ctx.fillStyle = "#f4f6f2";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.fillStyle = "#22312c";
  ctx.font = "bold 52px system-ui, sans-serif";
  ctx.fillText(settings.cityName, 64, 88);
  ctx.font = "28px system-ui, sans-serif";
  ctx.fillStyle = "#58635f";
  ctx.fillText(`${city.cityType} / Level ${city.level}`, 64, 130);

  const originX = 600;
  const originY = 170;
  const tileW = 86;
  const tileH = 42;

  for (let y = 0; y < 9; y += 1) {
    for (let x = 0; x < 10; x += 1) {
      const p = isoPx(x, y, originX, originY, tileW, tileH);
      ctx.beginPath();
      ctx.moveTo(p.x, p.y);
      ctx.lineTo(p.x + tileW / 2, p.y + tileH / 2);
      ctx.lineTo(p.x, p.y + tileH);
      ctx.lineTo(p.x - tileW / 2, p.y + tileH / 2);
      ctx.closePath();
      ctx.fillStyle = x === 5 || y === 4 ? "#d8d0bd" : "#dcead7";
      ctx.fill();
      ctx.strokeStyle = "#c3d4c1";
      ctx.stroke();
    }
  }

  for (const building of city.buildings) {
    const category = categoryMap[building.categoryId];
    const p = isoPx(building.x, building.y, originX, originY, tileW, tileH);
    const height = 34 + building.level * 18;
    ctx.fillStyle = category.color;
    ctx.fillRect(p.x - 22, p.y + 10 - height, 44, height);
    ctx.fillStyle = category.accent;
    ctx.fillRect(p.x - 14, p.y + 20 - height, 28, 10);
    ctx.fillStyle = "#46564f";
    ctx.fillRect(p.x - 26, p.y + 10, 52, 18);
  }

  ctx.fillStyle = "#22312c";
  ctx.font = "28px system-ui, sans-serif";
  wrapText(ctx, city.monthlySummary, 64, 660, 1040, 34);
  return canvas.toDataURL("image/png");
}

function inferStoreName(lines: string[]): string {
  const ignored = /(領収|レシート|receipt|電話|tel|登録番号|合計|小計|税|日時|担当|お買上|支払|釣銭|ポイント)/i;
  const candidate = lines.find((line) => !ignored.test(line) && !/^\d/.test(line) && line.length <= 32);
  return candidate ?? "未設定の店";
}

function inferPaymentMethod(text: string): string {
  if (/クレジット|visa|master|amex|jcb|カード/i.test(text)) return "クレカ";
  if (/suica|pasmo|ic|電子マネー|paypay|楽天pay|交通系/i.test(text)) return "電子マネー";
  if (/現金|お預り|お預かり|釣銭/.test(text)) return "現金";
  return "未設定";
}

function inferItems(lines: string[]): ReceiptItem[] {
  const ignored = /(合計|小計|税|対象|お預|預り|釣銭|支払|現金|クレジット|電子マネー|ポイント|登録番号|tel|電話|領収|レシート)/i;
  const items: ReceiptItem[] = [];

  for (const line of lines) {
    if (ignored.test(line)) continue;
    const match = line.match(/^(.+?)[\s　]+(?:[¥￥])?([0-9][0-9,]{1,7})\s*円?$/);
    if (!match) continue;
    const name = match[1].replace(/^[*\-\s]+/, "").trim();
    const price = parseAmount(match[2]);
    if (!name || price <= 0) continue;
    const categoryId = inferCategory(name);
    items.push({ id: uid("item"), name, price, categoryId });
  }

  return items.slice(0, 24);
}

function inferTotalAmount(text: string, items: ReceiptItem[]): number {
  const labeled = text.match(/(?:合\s*計|総\s*額|お支払(?:い)?金額|税込(?:合計)?|お買上げ?)[^\d¥￥]*[¥￥]?\s*([0-9][0-9,]{1,8})/);
  if (labeled) return parseAmount(labeled[1]);

  const amounts = [...text.matchAll(/[¥￥]?\s*([0-9][0-9,]{1,8})\s*円?/g)]
    .map((match) => parseAmount(match[1]))
    .filter((amount) => amount > 0 && amount < 10000000);

  if (amounts.length > 0) return Math.max(...amounts);
  return sum(items.map((item) => item.price));
}

function inferTaxAmount(text: string): number {
  const match = text.match(/(?:消費税|税額|内税|外税)[^\d¥￥]*[¥￥]?\s*([0-9][0-9,]{0,7})/);
  return match ? parseAmount(match[1]) : 0;
}

function parseAmount(value: string): number {
  return Number(value.replace(/,/g, ""));
}

function pad(value: number): string {
  return String(value).padStart(2, "0");
}

function sum(values: number[]): number {
  return values.reduce((total, value) => total + value, 0);
}

function startOfWeek(date: Date): Date {
  const result = new Date(date);
  const day = result.getDay();
  result.setHours(0, 0, 0, 0);
  result.setDate(result.getDate() - day);
  return result;
}

function endOfDay(date: Date): Date {
  const result = new Date(date);
  result.setHours(23, 59, 59, 999);
  return result;
}

function buildingLevel(stat: CategoryStats): number {
  const countGrowth = Math.floor(stat.count / 3);
  const amountGrowth = stat.total > 0 ? Math.floor(Math.log10(stat.total + 1) - 2.4) : 0;
  const freeBoost = stat.freeCount >= 2 ? 1 : 0;
  return Math.max(1, Math.min(5, 1 + countGrowth + amountGrowth + freeBoost));
}

function calculateBalanceScore(stats: CategoryStats[]): number {
  if (stats.length <= 1) return stats.length === 1 ? 0.25 : 0;
  const total = sum(stats.map((stat) => stat.total + stat.freeCount * 500));
  if (total <= 0) return Math.min(1, stats.length / 6);
  const entropy = -stats.reduce((score, stat) => {
    const ratio = (stat.total + stat.freeCount * 500) / total;
    return ratio > 0 ? score + ratio * Math.log(ratio) : score;
  }, 0);
  return Math.min(1, entropy / Math.log(Math.min(stats.length, 8)));
}

function determineCityType(stats: CategoryStats[], balance: number): string {
  if (stats.length === 0) return "はじまりの街";
  if (stats.length >= 5 && balance > 0.78) return "バランス都市";

  const grouped = {
    "グルメ都市": totalFor(stats, ["food", "cafe"]),
    "文化都市": totalFor(stats, ["education", "entertainment"]),
    "移動都市": totalFor(stats, ["transport", "travel"]),
    "生活都市": totalFor(stats, ["daily", "housing", "medical"]),
    "ファッション都市": totalFor(stats, ["fashion", "beauty"]),
    "デジタル都市": totalFor(stats, ["subscription"]),
    "ギフト都市": totalFor(stats, ["gift"]),
  };

  return Object.entries(grouped).sort((a, b) => b[1] - a[1])[0][0];
}

function totalFor(stats: CategoryStats[], ids: CategoryId[]): number {
  return stats
    .filter((stat) => ids.includes(stat.categoryId))
    .reduce((total, stat) => total + stat.total + stat.freeCount * 500, 0);
}

function determineTitle(stats: CategoryStats[], budgetRatio: number, streakDays: number, balance: number): string {
  const top = stats[0];
  if (streakDays >= 30) return "記録都市の創設者";
  if (budgetRatio > 0 && budgetRatio <= 1 && stats.length >= 3) return "整った街の市長";
  if (balance > 0.82 && stats.length >= 5) return "多様性の街づくり人";
  if (!top) return "新米都市開発者";
  if (top.categoryId === "cafe") return "カフェ通りの設計者";
  if (top.categoryId === "education") return "知の都市の市長";
  if (top.categoryId === "transport" || top.categoryId === "travel") return "移動都市プランナー";
  if (top.categoryId === "food") return "食文化都市の管理人";
  return "暮らしを眺める都市開発者";
}

function determineBadges(stats: CategoryStats[], budgetRatio: number, streakDays: number, balance: number): string[] {
  const badges: string[] = [];
  if (stats.some((stat) => stat.categoryId === "cafe" && stat.count >= 5)) badges.push("カフェ通り誕生");
  if (stats.some((stat) => stat.categoryId === "education")) badges.push("小さな本屋が開店");
  if (stats.some((stat) => stat.categoryId === "travel")) badges.push("駅が開通");
  if (budgetRatio > 0 && budgetRatio <= 1) badges.push("街路が整備中");
  if (streakDays >= 7) badges.push("新しい住民が到着");
  if (balance > 0.78 && stats.length >= 4) badges.push("バランス広場");
  return badges.slice(0, 6);
}

function makeResidentComment(stats: CategoryStats[], mood: CityState["budgetMood"], streakDays: number): string {
  if (stats.length === 0) return "中央広場が静かに開いています。最初の記録を待っているようです。";
  if (mood === "busy") return "今月の街は少しにぎやかになっています。来週は道を整える時間を作れそうです。";
  if (streakDays >= 7) return `${streakDays}日続けて記録が残っています。街に新しい住民がやってきました。`;

  const top = stats[0];
  const category = categoryMap[top.categoryId];
  const comments: Record<CategoryId, string> = {
    food: "フードエリアに香りのある通りが増えてきました。",
    cafe: "カフェ通りに朝の灯りがよく似合っています。",
    transport: "駅前がどんどん便利になってきました。",
    daily: "住宅街と生活施設のまわりが落ち着いています。",
    fashion: "ショップ街の看板が少し華やかになりました。",
    entertainment: "劇場前に人が集まりはじめています。",
    education: "図書館のまわりが静かににぎわっています。",
    beauty: "サロン通りにやわらかい光が増えました。",
    medical: "メディカルエリアが街の安心を支えています。",
    travel: "旅の区画に遠くへ続く道が伸びています。",
    subscription: "デジタルエリアの塔にシアンの光が灯りました。",
    gift: "ギフト広場に花屋と小さなベンチが増えました。",
    housing: "住宅街の夜景が穏やかに整っています。",
    other: "ミステリーエリアに不思議な施設ができました。",
  };

  return comments[top.categoryId] ?? `${category.area}が少し育っています。`;
}

function makeMonthlySummary(cityType: string, stats: CategoryStats[], mood: CityState["budgetMood"], freeActionCount: number): string {
  if (stats.length === 0) return "今月の街は、まだ何もない土地から始まっています。";
  const topNames = stats.slice(0, 2).map((stat) => categoryMap[stat.categoryId].name).join("と");
  const moodText =
    mood === "busy"
      ? "街は少し混み合っていますが、整える余地も見えています。"
      : mood === "balanced"
        ? "にぎわいと落ち着きの境目にある街です。"
        : "道や広場が落ち着いて整っています。";
  const freeText = freeActionCount > 0 ? `無料行動も${freeActionCount}件残り、お金を使わない時間も街に反映されています。` : "";
  return `今月のあなたの街は${cityType}です。${topNames}の区画がよく育ちました。${moodText}${freeText}`;
}

function calculateStreak(receipts: ReceiptRecord[], baseDate: Date): number {
  const dayKeys = new Set(
    receipts.map((receipt) => {
      const date = new Date(receipt.purchasedAt);
      return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
    }),
  );
  let streak = 0;
  const cursor = new Date(baseDate);
  cursor.setHours(12, 0, 0, 0);

  while (dayKeys.has(todayInputValue(cursor))) {
    streak += 1;
    cursor.setDate(cursor.getDate() - 1);
  }

  return streak;
}

function isoPx(x: number, y: number, originX: number, originY: number, tileW: number, tileH: number) {
  return {
    x: originX + (x - y) * (tileW / 2),
    y: originY + (x + y) * (tileH / 2),
  };
}

function wrapText(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, maxWidth: number, lineHeight: number) {
  const chars = text.split("");
  let line = "";
  let lineY = y;
  for (const char of chars) {
    const testLine = line + char;
    if (ctx.measureText(testLine).width > maxWidth && line) {
      ctx.fillText(line, x, lineY);
      line = char;
      lineY += lineHeight;
    } else {
      line = testLine;
    }
  }
  if (line) ctx.fillText(line, x, lineY);
}
