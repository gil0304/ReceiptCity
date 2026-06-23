import {
  Archive,
  BarChart3,
  BookOpen,
  Box,
  Building2,
  CalendarDays,
  Camera,
  Check,
  ChevronRight,
  Clapperboard,
  Coffee,
  Download,
  FileText,
  Gift,
  HeartPulse,
  Home,
  House,
  ImageDown,
  Landmark,
  Leaf,
  Menu,
  Pencil,
  Plane,
  Plus,
  RadioTower,
  ReceiptText,
  RefreshCw,
  Save,
  Settings,
  Share2,
  Shirt,
  Sparkles,
  Train,
  Trash2,
  Upload,
  Users,
  Utensils,
  WalletCards,
  Wand2,
  X,
  type LucideIcon,
} from "lucide-react";
import { useEffect, useMemo, useRef, useState, type ChangeEvent, type CSSProperties } from "react";
import { CityScene3D } from "./CityScene3D";
import { categories, categoryMap, createSampleReceipts, defaultSettings, freeActions, friendCities } from "./data";
import {
  dateLabel,
  deriveCityState,
  drawCityImage,
  formatYen,
  inferCategory,
  makeCategoryStats,
  makeDailyTotals,
  makeShareText,
  makeSnapshots,
  parseReceiptText,
  receiptsForPeriod,
  shortDateLabel,
  timeInputValue,
  todayInputValue,
  uid,
} from "./logic";
import type { AppSettings, BuildingView, CategoryId, CityState, ReceiptItem, ReceiptRecord } from "./types";

type TabId = "city" | "record" | "reports" | "calendar" | "archive" | "friends" | "settings";
type ReportPeriod = "today" | "week" | "month" | "year";
type CSSVars = CSSProperties & Record<`--${string}`, string | number>;

interface ReceiptDraft {
  storeName: string;
  date: string;
  time: string;
  totalAmount: number;
  taxAmount: number;
  paymentMethod: string;
  categoryId: CategoryId;
  items: ReceiptItem[];
  memo: string;
  ocrText: string;
  imageName?: string;
  imageDataUrl?: string;
}

interface EvolutionEvent {
  categoryId: CategoryId;
  title: string;
  detail: string;
}

const navItems: Array<{ id: TabId; label: string; icon: LucideIcon }> = [
  { id: "city", label: "街", icon: Building2 },
  { id: "record", label: "記録", icon: Camera },
  { id: "reports", label: "レポート", icon: BarChart3 },
  { id: "calendar", label: "カレンダー", icon: CalendarDays },
  { id: "archive", label: "アーカイブ", icon: Archive },
  { id: "friends", label: "フレンド", icon: Users },
  { id: "settings", label: "設定", icon: Settings },
];

const categoryIcons: Record<CategoryId, LucideIcon> = {
  food: Utensils,
  cafe: Coffee,
  transport: Train,
  daily: Home,
  fashion: Shirt,
  entertainment: Clapperboard,
  education: BookOpen,
  beauty: Sparkles,
  medical: HeartPulse,
  travel: Plane,
  subscription: RadioTower,
  gift: Gift,
  housing: House,
  other: Box,
};

function createEmptyDraft(): ReceiptDraft {
  return {
    storeName: "",
    date: todayInputValue(),
    time: timeInputValue(),
    totalAmount: 0,
    taxAmount: 0,
    paymentMethod: "未設定",
    categoryId: "food",
    items: [],
    memo: "",
    ocrText:
      "セブンイレブン\n2026年6月15日 12:32\nおにぎり 180\nお茶 130\n合計 310円\n消費税 23円\n現金",
  };
}

function App() {
  const [activeTab, setActiveTab] = useState<TabId>("city");
  const [menuOpen, setMenuOpen] = useState(false);
  const [receipts, setReceipts] = useLocalStorage<ReceiptRecord[]>("receipt-city:receipts", () => createSampleReceipts());
  const [settings, setSettings] = useLocalStorage<AppSettings>("receipt-city:settings", () => defaultSettings);
  const [draft, setDraft] = useState<ReceiptDraft>(() => createEmptyDraft());
  const [selectedBuildingId, setSelectedBuildingId] = useState<string | null>(null);
  const [evolution, setEvolution] = useState<EvolutionEvent | null>(null);
  const [toast, setToast] = useState<string | null>(null);

  const city = useMemo(() => deriveCityState(receipts, settings), [receipts, settings]);
  const snapshots = useMemo(() => makeSnapshots(receipts, settings), [receipts, settings]);
  const selectedBuilding = useMemo(
    () => city.buildings.find((building) => building.id === selectedBuildingId) ?? null,
    [city.buildings, selectedBuildingId],
  );

  useEffect(() => {
    if (!evolution) return;
    const timeout = window.setTimeout(() => setEvolution(null), 3200);
    return () => window.clearTimeout(timeout);
  }, [evolution]);

  useEffect(() => {
    if (!toast) return;
    const timeout = window.setTimeout(() => setToast(null), 2600);
    return () => window.clearTimeout(timeout);
  }, [toast]);

  function updateDraft(patch: Partial<ReceiptDraft>) {
    setDraft((current) => ({ ...current, ...patch }));
  }

  function applyParsedReceipt() {
    const parsed = parseReceiptText(draft.ocrText);
    setDraft((current) => ({
      ...current,
      ...parsed,
      items: parsed.items.length > 0 ? parsed.items : current.items,
      imageName: current.imageName,
      imageDataUrl: current.imageDataUrl,
      ocrText: current.ocrText,
    }));
    setToast("読み取り結果を反映しました");
  }

  function addItem() {
    const categoryId = draft.categoryId;
    updateDraft({
      items: [...draft.items, { id: uid("item"), name: "", price: 0, categoryId }],
    });
  }

  function updateItem(itemId: string, patch: Partial<ReceiptItem>) {
    const items = draft.items.map((item) => (item.id === itemId ? { ...item, ...patch } : item));
    const categoryId = inferCategory(draft.storeName, items, draft.memo);
    updateDraft({ items, categoryId });
  }

  function removeItem(itemId: string) {
    updateDraft({ items: draft.items.filter((item) => item.id !== itemId) });
  }

  function handleImageChange(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      updateDraft({
        imageName: file.name,
        imageDataUrl: typeof reader.result === "string" ? reader.result : undefined,
      });
    };
    reader.readAsDataURL(file);
  }

  function saveReceipt() {
    const purchasedAt = new Date(`${draft.date}T${draft.time || "12:00"}:00`).toISOString();
    const items = draft.items
      .filter((item) => item.name.trim() || item.price > 0)
      .map((item) => ({
        ...item,
        name: item.name.trim() || "品目",
        categoryId: item.categoryId || draft.categoryId,
        price: Number(item.price) || 0,
      }));

    const receipt: ReceiptRecord = {
      id: uid("receipt"),
      storeName: draft.storeName.trim() || "未設定の店",
      purchasedAt,
      totalAmount: Number(draft.totalAmount) || 0,
      taxAmount: Number(draft.taxAmount) || 0,
      paymentMethod: draft.paymentMethod.trim() || "未設定",
      categoryId: draft.categoryId,
      items,
      memo: draft.memo.trim(),
      sourceType: "receipt",
      imageName: draft.imageName,
      imageDataUrl: settings.imageMode === "delete_after_ocr" ? undefined : draft.imageDataUrl,
      createdAt: new Date().toISOString(),
    };

    setReceipts((current) => [receipt, ...current]);
    setEvolution({
      categoryId: receipt.categoryId,
      title: `${categoryMap[receipt.categoryId].area}が発展しました`,
      detail: makeImpactText(receipt),
    });
    setDraft(createEmptyDraft());
    setActiveTab("city");
    setSelectedBuildingId(`building-${receipt.categoryId}`);
  }

  function recordFreeAction(action: (typeof freeActions)[number]) {
    const receipt: ReceiptRecord = {
      id: uid("free"),
      storeName: action.label,
      purchasedAt: new Date().toISOString(),
      totalAmount: 0,
      taxAmount: 0,
      paymentMethod: "無料行動",
      categoryId: action.categoryId,
      items: [],
      memo: action.memo,
      sourceType: "free",
      freeAction: action.label,
      createdAt: new Date().toISOString(),
    };
    setReceipts((current) => [receipt, ...current]);
    setEvolution({
      categoryId: action.categoryId,
      title: `${categoryMap[action.categoryId].area}が整いました`,
      detail: action.memo,
    });
    setActiveTab("city");
  }

  function deleteReceipt(receiptId: string) {
    setReceipts((current) => current.filter((receipt) => receipt.id !== receiptId));
    setToast("記録を削除しました");
  }

  async function shareCity() {
    const text = makeShareText(city, settings);
    if (typeof navigator.share === "function") {
      await navigator.share({ title: settings.cityName, text }).catch(() => undefined);
    } else if (navigator.clipboard) {
      await navigator.clipboard.writeText(text);
      setToast("共有テキストをコピーしました");
    } else {
      setToast("共有テキストを作成しました");
    }
  }

  function downloadCityImage() {
    const dataUrl = drawCityImage(city, settings);
    if (!dataUrl) return;
    const link = document.createElement("a");
    link.href = dataUrl;
    link.download = `${settings.cityName}-${city.monthKey}.png`;
    link.click();
  }

  function exportBackup() {
    const blob = new Blob([JSON.stringify({ version: 1, exportedAt: new Date().toISOString(), settings, receipts }, null, 2)], {
      type: "application/json",
    });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(blob);
    link.download = `receipt-city-backup-${todayInputValue()}.json`;
    link.click();
    URL.revokeObjectURL(link.href);
  }

  function importBackup(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      try {
        const payload = JSON.parse(String(reader.result));
        if (Array.isArray(payload.receipts)) setReceipts(payload.receipts);
        if (payload.settings) setSettings({ ...defaultSettings, ...payload.settings });
        setToast("バックアップを読み込みました");
      } catch {
        setToast("読み込みに失敗しました");
      }
    };
    reader.readAsText(file);
  }

  function resetToDemo() {
    setReceipts(createSampleReceipts());
    setSettings(defaultSettings);
    setSelectedBuildingId(null);
    setToast("デモデータを再投入しました");
  }

  function clearReceipts() {
    if (!window.confirm("すべての記録を削除しますか？")) return;
    setReceipts([]);
    setSelectedBuildingId(null);
    setToast("記録を空にしました");
  }

  return (
    <div className={`app theme-${settings.theme} mood-${city.budgetMood}`}>
      <aside className={`sidebar ${menuOpen ? "is-open" : ""}`}>
        <div className="brand">
          <Landmark aria-hidden="true" />
          <div>
            <strong>{settings.cityName}</strong>
            <span>{city.cityType}</span>
          </div>
        </div>
        <nav className="nav-list" aria-label="Receipt City">
          {navItems.map((item) => (
            <button
              key={item.id}
              className={activeTab === item.id ? "nav-item is-active" : "nav-item"}
              type="button"
              onClick={() => {
                setActiveTab(item.id);
                setMenuOpen(false);
              }}
            >
              <item.icon aria-hidden="true" />
              <span>{item.label}</span>
            </button>
          ))}
        </nav>
        <div className="sidebar-note">
          <span>Lv.{city.level}</span>
          <span>{city.population}人</span>
        </div>
      </aside>

      <main className="main">
        <header className="topbar">
          <button className="icon-button mobile-menu" type="button" onClick={() => setMenuOpen((value) => !value)} aria-label="メニュー">
            {menuOpen ? <X aria-hidden="true" /> : <Menu aria-hidden="true" />}
          </button>
          <div>
            <p className="eyebrow">{city.monthKey}</p>
            <h1>{navItems.find((item) => item.id === activeTab)?.label ?? "街"}</h1>
          </div>
          <div className="topbar-actions">
            <button className="icon-button" type="button" onClick={shareCity} aria-label="街を共有">
              <Share2 aria-hidden="true" />
            </button>
            <button className="primary-action" type="button" onClick={() => setActiveTab("record")}>
              <Camera aria-hidden="true" />
              <span>レシート</span>
            </button>
          </div>
        </header>

        {activeTab === "city" && (
          <CityScreen
            city={city}
            settings={settings}
            receipts={receipts}
            selectedBuilding={selectedBuilding}
            onSelectBuilding={setSelectedBuildingId}
            onRecord={() => setActiveTab("record")}
            onDownloadImage={downloadCityImage}
            onDeleteReceipt={deleteReceipt}
          />
        )}
        {activeTab === "record" && (
          <RecordScreen
            draft={draft}
            onDraftChange={updateDraft}
            onParse={applyParsedReceipt}
            onSave={saveReceipt}
            onImageChange={handleImageChange}
            onAddItem={addItem}
            onUpdateItem={updateItem}
            onRemoveItem={removeItem}
            onFreeAction={recordFreeAction}
          />
        )}
        {activeTab === "reports" && <ReportsScreen receipts={receipts} city={city} settings={settings} />}
        {activeTab === "calendar" && <CalendarScreen receipts={receipts} />}
        {activeTab === "archive" && <ArchiveScreen snapshots={snapshots} />}
        {activeTab === "friends" && <FriendsScreen />}
        {activeTab === "settings" && (
          <SettingsScreen
            settings={settings}
            onSettingsChange={setSettings}
            onExport={exportBackup}
            onImport={importBackup}
            onResetDemo={resetToDemo}
            onClearReceipts={clearReceipts}
          />
        )}
      </main>

      {evolution && <EvolutionOverlay event={evolution} onClose={() => setEvolution(null)} />}
      {toast && <div className="toast">{toast}</div>}
    </div>
  );
}

interface CityScreenProps {
  city: CityState;
  settings: AppSettings;
  receipts: ReceiptRecord[];
  selectedBuilding: BuildingView | null;
  onSelectBuilding: (id: string | null) => void;
  onRecord: () => void;
  onDownloadImage: () => void;
  onDeleteReceipt: (id: string) => void;
}

function CityScreen({
  city,
  settings,
  receipts,
  selectedBuilding,
  onSelectBuilding,
  onRecord,
  onDownloadImage,
  onDeleteReceipt,
}: CityScreenProps) {
  const recentReceipts = receipts.slice(0, 6);
  return (
    <section className="screen city-screen">
      <div className="city-experience">
        <CityScene3D city={city} settings={settings} selectedBuildingId={selectedBuilding?.id ?? null} onSelectBuilding={onSelectBuilding} />
        <div className="city-scene-overlay">
          <div className="stat-grid city-scene-stats">
            <Metric icon={ReceiptText} label="今日" value={formatYen(city.todayAmount)} />
            <Metric icon={BarChart3} label="今週" value={formatYen(city.weeklyAmount)} />
            <Metric icon={WalletCards} label="予算残高" value={formatYen(city.budgetRemaining)} />
            <Metric icon={Leaf} label="連続記録" value={`${city.streakDays}日`} />
          </div>
          <div className="city-scene-actions">
            <button className="primary-action" type="button" onClick={onRecord}>
              <Camera aria-hidden="true" />
              <span>記録する</span>
            </button>
            <button className="ghost-action" type="button" onClick={onDownloadImage}>
              <ImageDown aria-hidden="true" />
              <span>街画像</span>
            </button>
            <div className="city-type-pill">{city.title}</div>
          </div>
          <div className="city-scene-comment">
            <p className="eyebrow">住民コメント</p>
            <strong>{city.cityType}</strong>
            <span>{city.residentComment}</span>
          </div>
        </div>
      </div>

      <div className="city-undergrid">
        <aside className="inspector">
          <div className="panel resident-panel">
            <div className="panel-heading">
              <div>
                <p className="eyebrow">住民コメント</p>
                <h2>{city.cityType}</h2>
              </div>
              <Sparkles aria-hidden="true" />
            </div>
            <p>{city.residentComment}</p>
            <div className="budget-meter" aria-label="予算進捗">
              <span style={{ inlineSize: `${Math.min(100, city.budgetRatio * 100)}%` }} />
            </div>
            <small>{city.monthlySummary}</small>
          </div>

          {selectedBuilding ? (
            <BuildingDetail building={selectedBuilding} receipts={receipts} onClose={() => onSelectBuilding(null)} onDeleteReceipt={onDeleteReceipt} />
          ) : (
            <div className="panel">
              <div className="panel-heading">
                <div>
                  <p className="eyebrow">最近できたもの</p>
                  <h2>街の変化</h2>
                </div>
                <Building2 aria-hidden="true" />
              </div>
              <div className="change-list">
                {city.buildings.slice(0, 4).map((building) => {
                  const Icon = categoryIcons[building.categoryId];
                  return (
                    <button key={building.id} className="change-row" type="button" onClick={() => onSelectBuilding(building.id)}>
                      <span style={{ background: categoryMap[building.categoryId].color }}>
                        <Icon aria-hidden="true" />
                      </span>
                      <div>
                        <strong>{building.name}</strong>
                        <small>
                          Lv.{building.level} / {building.relatedCount}回
                        </small>
                      </div>
                      <ChevronRight aria-hidden="true" />
                    </button>
                  );
                })}
                {city.buildings.length === 0 && <p className="empty-text">中央広場だけが静かに開いています。</p>}
              </div>
            </div>
          )}

          <div className="panel receipt-history">
            <div className="panel-heading">
              <div>
                <p className="eyebrow">履歴</p>
                <h2>最近の記録</h2>
              </div>
              <FileText aria-hidden="true" />
            </div>
            {recentReceipts.map((receipt) => (
              <ReceiptRow key={receipt.id} receipt={receipt} onDelete={onDeleteReceipt} compact />
            ))}
            {recentReceipts.length === 0 && <p className="empty-text">まだ記録がありません。</p>}
          </div>
        </aside>
      </div>
    </section>
  );
}

function CityMap({
  city,
  settings,
  selectedBuildingId,
  onSelectBuilding,
}: {
  city: CityState;
  settings: AppSettings;
  selectedBuildingId: string | null;
  onSelectBuilding: (id: string) => void;
}) {
  const tiles = [];
  for (let y = 0; y < 9; y += 1) {
    for (let x = 0; x < 10; x += 1) {
      tiles.push({ x, y, road: x === 5 || y === 4 || (x >= 2 && x <= 7 && y === 7) });
    }
  }

  return (
    <div className={`city-map theme-surface-${settings.theme}`} aria-label="現在の街">
      <div className="skyline">
        <span>{timeToneLabel()}</span>
        <span>{seasonLabel()}</span>
      </div>
      <div className="iso-world">
        {tiles.map((tile) => {
          const position = isoPercent(tile.x, tile.y);
          return (
            <span
              key={`${tile.x}-${tile.y}`}
              className={tile.road ? "iso-tile is-road" : "iso-tile"}
              style={{ left: `${position.left}%`, top: `${position.top}%` }}
            />
          );
        })}

        <button
          className="building city-hall"
          type="button"
          style={buildingStyle(5, 4, "#59665f", "#dfe7dd", 4)}
          aria-label="中央市役所"
        >
          <span className="building-top" />
          <span className="building-body">
            <Landmark aria-hidden="true" />
          </span>
          <small>中央市役所</small>
        </button>

        {city.buildings.map((building) => {
          const category = categoryMap[building.categoryId];
          const Icon = categoryIcons[building.categoryId];
          return (
            <button
              key={building.id}
              className={selectedBuildingId === building.id ? "building is-selected" : "building"}
              type="button"
              style={buildingStyle(building.x, building.y, category.color, category.accent, building.level)}
              onClick={() => onSelectBuilding(building.id)}
              aria-label={`${building.name} 詳細`}
            >
              <span className="building-top" />
              <span className="building-body">
                <Icon aria-hidden="true" />
              </span>
              <small>{category.shortName}</small>
            </button>
          );
        })}

        {Array.from({ length: Math.min(14, 4 + city.freeActionCount + Math.floor(city.population / 22)) }).map((_, index) => {
          const x = 1 + ((index * 3) % 8);
          const y = 2 + ((index * 5) % 6);
          const p = isoPercent(x + 0.2, y + 0.35);
          return <span key={index} className="citizen" style={{ left: `${p.left}%`, top: `${p.top}%`, animationDelay: `${index * 0.2}s` }} />;
        })}

        {city.budgetMood === "busy" && (
          <>
            <span className="construction" style={buildingStyle(6.2, 4.9, "#d2a334", "#fff0a8", 1)} />
            <span className="construction" style={buildingStyle(4.1, 4.2, "#d2a334", "#fff0a8", 1)} />
          </>
        )}
      </div>
    </div>
  );
}

interface RecordScreenProps {
  draft: ReceiptDraft;
  onDraftChange: (patch: Partial<ReceiptDraft>) => void;
  onParse: () => void;
  onSave: () => void;
  onImageChange: (event: ChangeEvent<HTMLInputElement>) => void;
  onAddItem: () => void;
  onUpdateItem: (itemId: string, patch: Partial<ReceiptItem>) => void;
  onRemoveItem: (itemId: string) => void;
  onFreeAction: (action: (typeof freeActions)[number]) => void;
}

function RecordScreen({
  draft,
  onDraftChange,
  onParse,
  onSave,
  onImageChange,
  onAddItem,
  onUpdateItem,
  onRemoveItem,
  onFreeAction,
}: RecordScreenProps) {
  const CategoryIcon = categoryIcons[draft.categoryId];
  const category = categoryMap[draft.categoryId];
  const canSave = draft.storeName.trim().length > 0 || draft.totalAmount > 0 || draft.items.length > 0;

  return (
    <section className="screen record-screen">
      <div className="record-grid">
        <div className="panel scan-panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">レシート撮影</p>
              <h2>読み取り</h2>
            </div>
            <Camera aria-hidden="true" />
          </div>
          <label className="camera-drop">
            <input type="file" accept="image/*" capture="environment" onChange={onImageChange} />
            {draft.imageDataUrl ? (
              <img src={draft.imageDataUrl} alt="選択したレシート" />
            ) : (
              <span>
                <Camera aria-hidden="true" />
                <strong>画像を選択</strong>
              </span>
            )}
          </label>
          <label className="field">
            <span>OCRテキスト</span>
            <textarea value={draft.ocrText} onChange={(event) => onDraftChange({ ocrText: event.target.value })} rows={9} />
          </label>
          <button className="primary-action full" type="button" onClick={onParse}>
            <Wand2 aria-hidden="true" />
            <span>解析する</span>
          </button>
        </div>

        <div className="panel edit-panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">読み取り確認</p>
              <h2>支出データ</h2>
            </div>
            <Pencil aria-hidden="true" />
          </div>
          <div className="form-grid">
            <label className="field">
              <span>店名</span>
              <input value={draft.storeName} onChange={(event) => onDraftChange({ storeName: event.target.value })} />
            </label>
            <label className="field">
              <span>日付</span>
              <input type="date" value={draft.date} onChange={(event) => onDraftChange({ date: event.target.value })} />
            </label>
            <label className="field">
              <span>時刻</span>
              <input type="time" value={draft.time} onChange={(event) => onDraftChange({ time: event.target.value })} />
            </label>
            <label className="field">
              <span>合計金額</span>
              <input type="number" min="0" value={draft.totalAmount} onChange={(event) => onDraftChange({ totalAmount: Number(event.target.value) })} />
            </label>
            <label className="field">
              <span>税額</span>
              <input type="number" min="0" value={draft.taxAmount} onChange={(event) => onDraftChange({ taxAmount: Number(event.target.value) })} />
            </label>
            <label className="field">
              <span>支払い方法</span>
              <input value={draft.paymentMethod} onChange={(event) => onDraftChange({ paymentMethod: event.target.value })} />
            </label>
            <label className="field wide">
              <span>カテゴリ</span>
              <select value={draft.categoryId} onChange={(event) => onDraftChange({ categoryId: event.target.value as CategoryId })}>
                {categories.map((item) => (
                  <option key={item.id} value={item.id}>
                    {item.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="field wide">
              <span>メモ</span>
              <input value={draft.memo} onChange={(event) => onDraftChange({ memo: event.target.value })} />
            </label>
          </div>

          <div className="items-header">
            <strong>品目</strong>
            <button className="small-action" type="button" onClick={onAddItem}>
              <Plus aria-hidden="true" />
              <span>追加</span>
            </button>
          </div>
          <div className="item-list">
            {draft.items.map((item) => (
              <div className="item-row" key={item.id}>
                <input value={item.name} onChange={(event) => onUpdateItem(item.id, { name: event.target.value })} aria-label="品目名" />
                <input
                  type="number"
                  min="0"
                  value={item.price}
                  onChange={(event) => onUpdateItem(item.id, { price: Number(event.target.value) })}
                  aria-label="品目金額"
                />
                <select value={item.categoryId} onChange={(event) => onUpdateItem(item.id, { categoryId: event.target.value as CategoryId })} aria-label="品目カテゴリ">
                  {categories.map((categoryItem) => (
                    <option key={categoryItem.id} value={categoryItem.id}>
                      {categoryItem.name}
                    </option>
                  ))}
                </select>
                <button className="icon-button danger" type="button" onClick={() => onRemoveItem(item.id)} aria-label="品目を削除">
                  <Trash2 aria-hidden="true" />
                </button>
              </div>
            ))}
            {draft.items.length === 0 && <p className="empty-text">品目は未入力です。</p>}
          </div>
        </div>

        <div className="panel preview-panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">街への影響</p>
              <h2>{category.area}</h2>
            </div>
            <CategoryIcon aria-hidden="true" />
          </div>
          <div className="impact-card" style={{ "--impact-color": category.color, "--impact-accent": category.accent } as CSSVars}>
            <span>
              <CategoryIcon aria-hidden="true" />
            </span>
            <div>
              <strong>{makeDraftImpactText(draft)}</strong>
              <small>{formatYen(draft.totalAmount)} / {category.name}</small>
            </div>
          </div>
          <button className="primary-action full" type="button" onClick={onSave} disabled={!canSave}>
            <Save aria-hidden="true" />
            <span>街に反映</span>
          </button>
          <div className="free-actions">
            <div className="items-header">
              <strong>無料行動</strong>
            </div>
            <div className="free-action-grid">
              {freeActions.map((action) => {
                const Icon = categoryIcons[action.categoryId];
                return (
                  <button key={action.label} type="button" onClick={() => onFreeAction(action)}>
                    <Icon aria-hidden="true" />
                    <span>{action.label}</span>
                  </button>
                );
              })}
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

function ReportsScreen({ receipts, city, settings }: { receipts: ReceiptRecord[]; city: CityState; settings: AppSettings }) {
  const [period, setPeriod] = useState<ReportPeriod>("month");
  const periodReceipts = useMemo(() => receiptsForPeriod(receipts, period), [period, receipts]);
  const stats = useMemo(() => makeCategoryStats(periodReceipts), [periodReceipts]);
  const total = periodReceipts.reduce((sum, receipt) => sum + receipt.totalAmount, 0);
  const periodLabels: Record<ReportPeriod, string> = { today: "今日", week: "今週", month: "今月", year: "年間" };

  return (
    <section className="screen">
      <div className="report-tabs" role="tablist" aria-label="レポート期間">
        {Object.entries(periodLabels).map(([key, label]) => (
          <button key={key} type="button" className={period === key ? "is-active" : ""} onClick={() => setPeriod(key as ReportPeriod)}>
            {label}
          </button>
        ))}
      </div>

      <div className="report-grid">
        <div className="panel report-summary">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">{periodLabels[period]}の総評</p>
              <h2>{formatYen(total)}</h2>
            </div>
            <BarChart3 aria-hidden="true" />
          </div>
          <p>{period === "month" ? city.monthlySummary : makePeriodSummary(stats, periodLabels[period])}</p>
          <div className="summary-metrics">
            <Metric icon={ReceiptText} label="記録" value={`${periodReceipts.length}件`} />
            <Metric icon={Building2} label="成長エリア" value={stats[0] ? categoryMap[stats[0].categoryId].area : "中央広場"} />
            <Metric icon={WalletCards} label="月予算" value={formatYen(settings.monthlyBudget)} />
          </div>
        </div>

        <div className="panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">カテゴリ比率</p>
              <h2>支出バランス</h2>
            </div>
            <Sparkles aria-hidden="true" />
          </div>
          <CategoryBars stats={stats} total={Math.max(total, 1)} />
        </div>

        <div className="panel report-wide">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">記録一覧</p>
              <h2>{periodLabels[period]}</h2>
            </div>
            <FileText aria-hidden="true" />
          </div>
          <div className="receipt-list">
            {periodReceipts.map((receipt) => (
              <ReceiptRow key={receipt.id} receipt={receipt} compact />
            ))}
            {periodReceipts.length === 0 && <p className="empty-text">この期間の記録はありません。</p>}
          </div>
        </div>
      </div>
    </section>
  );
}

function CalendarScreen({ receipts }: { receipts: ReceiptRecord[] }) {
  const now = new Date();
  const firstDay = new Date(now.getFullYear(), now.getMonth(), 1);
  const daysInMonth = new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate();
  const dailyTotals = makeDailyTotals(receipts, now);
  const cells = [
    ...Array.from({ length: firstDay.getDay() }, (_, index) => ({ key: `blank-${index}`, day: 0 })),
    ...Array.from({ length: daysInMonth }, (_, index) => ({ key: `day-${index + 1}`, day: index + 1 })),
  ];

  return (
    <section className="screen">
      <div className="panel calendar-panel">
        <div className="panel-heading">
          <div>
            <p className="eyebrow">月間カレンダー</p>
            <h2>
              {now.getFullYear()}年{now.getMonth() + 1}月
            </h2>
          </div>
          <CalendarDays aria-hidden="true" />
        </div>
        <div className="weekday-grid">
          {["日", "月", "火", "水", "木", "金", "土"].map((day) => (
            <span key={day}>{day}</span>
          ))}
        </div>
        <div className="calendar-grid">
          {cells.map((cell) => {
            const data = cell.day ? dailyTotals.get(cell.day) : undefined;
            const topCategory = data?.categories[0];
            const Icon = topCategory ? categoryIcons[topCategory] : FileText;
            return (
              <div key={cell.key} className={cell.day ? "calendar-day" : "calendar-day is-blank"}>
                {cell.day > 0 && (
                  <>
                    <strong>{cell.day}</strong>
                    {data && (
                      <div>
                        <Icon aria-hidden="true" />
                        <span>{formatYen(data.amount)}</span>
                        <small>{data.count}件</small>
                      </div>
                    )}
                  </>
                )}
              </div>
            );
          })}
        </div>
      </div>
    </section>
  );
}

function ArchiveScreen({ snapshots }: { snapshots: ReturnType<typeof makeSnapshots> }) {
  return (
    <section className="screen">
      <div className="archive-grid">
        {snapshots.map((snapshot) => (
          <div key={snapshot.id} className="panel archive-card">
            <MiniCity buildings={snapshot.buildings} />
            <div className="archive-card-body">
              <p className="eyebrow">
                {snapshot.year}年{snapshot.month}月
              </p>
              <h2>{snapshot.cityType}</h2>
              <div className="archive-stats">
                <span>{formatYen(snapshot.totalAmount)}</span>
                <span>{snapshot.topArea}</span>
              </div>
              <p>{snapshot.summaryText}</p>
            </div>
          </div>
        ))}
        {snapshots.length === 0 && (
          <div className="panel empty-panel">
            <Archive aria-hidden="true" />
            <p>街アーカイブはまだありません。</p>
          </div>
        )}
      </div>
    </section>
  );
}

function FriendsScreen() {
  return (
    <section className="screen">
      <div className="friend-grid">
        {friendCities.map((friend) => (
          <div key={friend.id} className="panel friend-card">
            <MiniCity
              buildings={friend.categories.map((categoryId, index) => ({
                id: `${friend.id}-${categoryId}`,
                categoryId,
                name: categoryMap[categoryId].buildingNames[0],
                level: 2 + index,
                x: categoryMap[categoryId].x,
                y: categoryMap[categoryId].y,
                relatedAmount: 0,
                relatedCount: 0,
                relatedItemCount: 0,
                firstDate: new Date().toISOString(),
                latestDate: new Date().toISOString(),
                buildingType: "共有ビジュアル",
              }))}
            />
            <div className="friend-body">
              <p className="eyebrow">{friend.cityType}</p>
              <h2>{friend.name}</h2>
              <strong>{friend.title}</strong>
              <p>{friend.comment}</p>
            </div>
          </div>
        ))}
      </div>
    </section>
  );
}

interface SettingsScreenProps {
  settings: AppSettings;
  onSettingsChange: (settings: AppSettings | ((current: AppSettings) => AppSettings)) => void;
  onExport: () => void;
  onImport: (event: ChangeEvent<HTMLInputElement>) => void;
  onResetDemo: () => void;
  onClearReceipts: () => void;
}

function SettingsScreen({ settings, onSettingsChange, onExport, onImport, onResetDemo, onClearReceipts }: SettingsScreenProps) {
  return (
    <section className="screen settings-screen">
      <div className="settings-grid">
        <div className="panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">プロフィール</p>
              <h2>街の設定</h2>
            </div>
            <Settings aria-hidden="true" />
          </div>
          <label className="field">
            <span>街の名前</span>
            <input value={settings.cityName} onChange={(event) => onSettingsChange((current) => ({ ...current, cityName: event.target.value }))} />
          </label>
          <label className="field">
            <span>月全体の予算</span>
            <input
              type="number"
              min="0"
              value={settings.monthlyBudget}
              onChange={(event) => onSettingsChange((current) => ({ ...current, monthlyBudget: Number(event.target.value) }))}
            />
          </label>
          <label className="field">
            <span>街テーマ</span>
            <select value={settings.theme} onChange={(event) => onSettingsChange((current) => ({ ...current, theme: event.target.value as AppSettings["theme"] }))}>
              <option value="standard">標準</option>
              <option value="sakura">春</option>
              <option value="summer">夏</option>
              <option value="autumn">秋</option>
              <option value="winter">冬</option>
              <option value="night">夜</option>
            </select>
          </label>
          <label className="field">
            <span>レシート画像</span>
            <select
              value={settings.imageMode}
              onChange={(event) => onSettingsChange((current) => ({ ...current, imageMode: event.target.value as AppSettings["imageMode"] }))}
            >
              <option value="delete_after_ocr">OCR後に削除</option>
              <option value="local_only">端末内だけ保存</option>
              <option value="save_image">画像を保存</option>
              <option value="cloud_ready">クラウド保存予定</option>
            </select>
          </label>
          <label className="check-field">
            <input
              type="checkbox"
              checked={settings.shareVisualOnly}
              onChange={(event) => onSettingsChange((current) => ({ ...current, shareVisualOnly: event.target.checked }))}
            />
            <span>共有は街の見た目中心にする</span>
          </label>
        </div>

        <div className="panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">カテゴリ別予算</p>
              <h2>予算</h2>
            </div>
            <WalletCards aria-hidden="true" />
          </div>
          <div className="budget-input-list">
            {categories.slice(0, 10).map((category) => {
              const Icon = categoryIcons[category.id];
              return (
                <label key={category.id} className="budget-input-row">
                  <span style={{ background: category.color }}>
                    <Icon aria-hidden="true" />
                  </span>
                  <strong>{category.name}</strong>
                  <input
                    type="number"
                    min="0"
                    value={settings.categoryBudgets[category.id] ?? 0}
                    onChange={(event) =>
                      onSettingsChange((current) => ({
                        ...current,
                        categoryBudgets: {
                          ...current.categoryBudgets,
                          [category.id]: Number(event.target.value),
                        },
                      }))
                    }
                  />
                </label>
              );
            })}
          </div>
        </div>

        <div className="panel">
          <div className="panel-heading">
            <div>
              <p className="eyebrow">バックアップ</p>
              <h2>データ</h2>
            </div>
            <Archive aria-hidden="true" />
          </div>
          <div className="settings-actions">
            <button className="ghost-action" type="button" onClick={onExport}>
              <Download aria-hidden="true" />
              <span>書き出し</span>
            </button>
            <label className="ghost-action as-file">
              <Upload aria-hidden="true" />
              <span>読み込み</span>
              <input type="file" accept="application/json" onChange={onImport} />
            </label>
            <button className="ghost-action" type="button" onClick={onResetDemo}>
              <RefreshCw aria-hidden="true" />
              <span>デモ再投入</span>
            </button>
            <button className="ghost-action danger" type="button" onClick={onClearReceipts}>
              <Trash2 aria-hidden="true" />
              <span>記録を空にする</span>
            </button>
          </div>
        </div>
      </div>
    </section>
  );
}

function BuildingDetail({
  building,
  receipts,
  onClose,
  onDeleteReceipt,
}: {
  building: BuildingView;
  receipts: ReceiptRecord[];
  onClose: () => void;
  onDeleteReceipt: (id: string) => void;
}) {
  const category = categoryMap[building.categoryId];
  const related = receipts.filter((receipt) => receipt.categoryId === building.categoryId).slice(0, 6);
  const Icon = categoryIcons[building.categoryId];

  return (
    <div className="panel building-detail">
      <div className="panel-heading">
        <div>
          <p className="eyebrow">建物詳細</p>
          <h2>{building.name}</h2>
        </div>
        <button className="icon-button" type="button" onClick={onClose} aria-label="閉じる">
          <X aria-hidden="true" />
        </button>
      </div>
      <div className="building-badge" style={{ "--badge-color": category.color, "--badge-accent": category.accent } as CSSVars}>
        <Icon aria-hidden="true" />
        <div>
          <strong>Lv.{building.level} / {building.buildingType}</strong>
          <span>{category.name} / {category.area}</span>
        </div>
      </div>
      <dl className="detail-grid">
        <div>
          <dt>合計</dt>
          <dd>{formatYen(building.relatedAmount)}</dd>
        </div>
        <div>
          <dt>利用回数</dt>
          <dd>{building.relatedCount}回</dd>
        </div>
        <div>
          <dt>初回</dt>
          <dd>{shortDateLabel(building.firstDate)}</dd>
        </div>
        <div>
          <dt>最新</dt>
          <dd>{shortDateLabel(building.latestDate)}</dd>
        </div>
      </dl>
      <p className="detail-comment">{category.area}に対応する記録が積み重なっています。</p>
      <div className="receipt-list">
        {related.map((receipt) => (
          <ReceiptRow key={receipt.id} receipt={receipt} onDelete={onDeleteReceipt} compact />
        ))}
      </div>
    </div>
  );
}

function ReceiptRow({ receipt, onDelete, compact = false }: { receipt: ReceiptRecord; onDelete?: (id: string) => void; compact?: boolean }) {
  const category = categoryMap[receipt.categoryId];
  const Icon = categoryIcons[receipt.categoryId];
  return (
    <div className={compact ? "receipt-row is-compact" : "receipt-row"}>
      <span className="receipt-icon" style={{ background: category.color }}>
        <Icon aria-hidden="true" />
      </span>
      <div>
        <strong>{receipt.storeName}</strong>
        <small>
          {dateLabel(receipt.purchasedAt)} / {category.name}
        </small>
      </div>
      <b>{receipt.sourceType === "free" ? "無料" : formatYen(receipt.totalAmount)}</b>
      {onDelete && (
        <button className="icon-button danger" type="button" onClick={() => onDelete(receipt.id)} aria-label="削除">
          <Trash2 aria-hidden="true" />
        </button>
      )}
    </div>
  );
}

function CategoryBars({ stats, total }: { stats: ReturnType<typeof makeCategoryStats>; total: number }) {
  return (
    <div className="category-bars">
      {stats.map((stat) => {
        const category = categoryMap[stat.categoryId];
        const Icon = categoryIcons[stat.categoryId];
        const ratio = Math.max(5, Math.round((stat.total / total) * 100));
        return (
          <div className="category-bar" key={stat.categoryId}>
            <span style={{ background: category.color }}>
              <Icon aria-hidden="true" />
            </span>
            <div>
              <strong>{category.name}</strong>
              <div className="bar-track">
                <i style={{ inlineSize: `${ratio}%`, background: category.color }} />
              </div>
            </div>
            <b>{formatYen(stat.total)}</b>
          </div>
        );
      })}
      {stats.length === 0 && <p className="empty-text">カテゴリデータはまだありません。</p>}
    </div>
  );
}

function MiniCity({ buildings }: { buildings: BuildingView[] }) {
  const shownBuildings = buildings.slice(0, 6);
  return (
    <div className="mini-city">
      {shownBuildings.map((building, index) => {
        const category = categoryMap[building.categoryId];
        return (
          <span
            key={`${building.id}-${index}`}
            style={
              {
                "--mini-color": category.color,
                "--mini-height": `${18 + building.level * 7}px`,
                left: `${16 + index * 13}%`,
                bottom: `${20 + (index % 2) * 10}%`,
              } as CSSVars
            }
          />
        );
      })}
      <i />
    </div>
  );
}

function Metric({ icon: Icon, label, value }: { icon: LucideIcon; label: string; value: string }) {
  return (
    <div className="metric">
      <Icon aria-hidden="true" />
      <div>
        <span>{label}</span>
        <strong>{value}</strong>
      </div>
    </div>
  );
}

function EvolutionOverlay({ event, onClose }: { event: EvolutionEvent; onClose: () => void }) {
  const category = categoryMap[event.categoryId];
  const Icon = categoryIcons[event.categoryId];
  return (
    <div className="evolution-overlay" role="status">
      <div className="evolution-card" style={{ "--evolution-color": category.color, "--evolution-accent": category.accent } as CSSVars}>
        <button className="icon-button" type="button" onClick={onClose} aria-label="閉じる">
          <X aria-hidden="true" />
        </button>
        <span className="evolution-burst">
          <Icon aria-hidden="true" />
        </span>
        <p className="eyebrow">街変化</p>
        <h2>{event.title}</h2>
        <p>{event.detail}</p>
      </div>
    </div>
  );
}

function useLocalStorage<T>(key: string, initialValue: () => T) {
  const [value, setValue] = useState<T>(() => {
    try {
      const stored = window.localStorage.getItem(key);
      return stored ? (JSON.parse(stored) as T) : initialValue();
    } catch {
      return initialValue();
    }
  });

  useEffect(() => {
    window.localStorage.setItem(key, JSON.stringify(value));
  }, [key, value]);

  return [value, setValue] as const;
}

function isoPercent(x: number, y: number) {
  return {
    left: 50 + (x - y) * 4.55,
    top: 12 + (x + y) * 3.82,
  };
}

function buildingStyle(x: number, y: number, color: string, accent: string, level: number): CSSVars {
  const p = isoPercent(x, y);
  return {
    left: `${p.left}%`,
    top: `${p.top}%`,
    "--building-color": color,
    "--building-accent": accent,
    "--building-height": `${30 + level * 15}px`,
    zIndex: Math.round((x + y) * 10 + 40),
  };
}

function makeDraftImpactText(draft: ReceiptDraft): string {
  const category = categoryMap[draft.categoryId];
  if (draft.totalAmount >= 10001) return `${category.area}に記憶に残るランドマーク候補が生まれます。`;
  if (draft.totalAmount >= 5001) return `${category.area}に大きめの施設が加わります。`;
  if (draft.totalAmount >= 1501) return `${category.area}に中型施設が建ちます。`;
  if (draft.totalAmount >= 501) return `${category.area}に小型店舗が増えます。`;
  return `${category.area}に小さな看板やベンチが増えます。`;
}

function makeImpactText(receipt: ReceiptRecord): string {
  const category = categoryMap[receipt.categoryId];
  if (receipt.totalAmount >= 10001) return `${receipt.storeName}の記録が、${category.area}の特別な景色として残りました。`;
  if (receipt.totalAmount === 0) return receipt.memo || `${category.area}が穏やかに整いました。`;
  return `${receipt.storeName}の記録で、${category.area}に新しい灯りが増えました。`;
}

function makePeriodSummary(stats: ReturnType<typeof makeCategoryStats>, label: string): string {
  if (stats.length === 0) return `${label}の街は静かです。`;
  const top = categoryMap[stats[0].categoryId];
  return `${label}は${top.area}がよく育っています。${top.name}の記録が街の表情を作っています。`;
}

function timeToneLabel(): string {
  const hour = new Date().getHours();
  if (hour < 5) return "深夜";
  if (hour < 11) return "朝";
  if (hour < 16) return "昼";
  if (hour < 19) return "夕方";
  return "夜";
}

function seasonLabel(): string {
  const month = new Date().getMonth() + 1;
  if (month >= 3 && month <= 5) return "春";
  if (month >= 6 && month <= 8) return "夏";
  if (month >= 9 && month <= 11) return "秋";
  return "冬";
}

export default App;
