export type CategoryId =
  | "food"
  | "cafe"
  | "transport"
  | "daily"
  | "fashion"
  | "entertainment"
  | "education"
  | "beauty"
  | "medical"
  | "travel"
  | "subscription"
  | "gift"
  | "housing"
  | "other";

export type CityParam =
  | "Food"
  | "Culture"
  | "Life"
  | "Mobility"
  | "Fashion"
  | "Health"
  | "Digital"
  | "Balance"
  | "Memory";

export type CityTheme = "standard" | "sakura" | "summer" | "autumn" | "winter" | "night";

export type ImageSaveMode = "delete_after_ocr" | "local_only" | "save_image" | "cloud_ready";

export interface Category {
  id: CategoryId;
  name: string;
  shortName: string;
  area: string;
  color: string;
  accent: string;
  param: CityParam;
  buildingNames: string[];
  keywords: string[];
  x: number;
  y: number;
}

export interface ReceiptItem {
  id: string;
  name: string;
  price: number;
  categoryId: CategoryId;
}

export interface ReceiptRecord {
  id: string;
  storeName: string;
  purchasedAt: string;
  totalAmount: number;
  taxAmount: number;
  paymentMethod: string;
  categoryId: CategoryId;
  items: ReceiptItem[];
  memo: string;
  sourceType: "receipt" | "free";
  freeAction?: string;
  imageName?: string;
  imageDataUrl?: string;
  createdAt: string;
}

export interface CategoryBudgetMap {
  [categoryId: string]: number | undefined;
}

export interface AppSettings {
  cityName: string;
  monthlyBudget: number;
  categoryBudgets: CategoryBudgetMap;
  theme: CityTheme;
  imageMode: ImageSaveMode;
  shareVisualOnly: boolean;
}

export interface CategoryStats {
  categoryId: CategoryId;
  total: number;
  count: number;
  itemCount: number;
  firstDate: string;
  lastDate: string;
  freeCount: number;
}

export interface BuildingView {
  id: string;
  categoryId: CategoryId;
  name: string;
  level: number;
  x: number;
  y: number;
  relatedAmount: number;
  relatedCount: number;
  relatedItemCount: number;
  firstDate: string;
  latestDate: string;
  buildingType: string;
}

export interface CitySnapshot {
  id: string;
  year: number;
  month: number;
  monthKey: string;
  cityType: string;
  totalAmount: number;
  topArea: string;
  summaryText: string;
  buildings: BuildingView[];
}

export interface CityState {
  monthKey: string;
  totalAmount: number;
  todayAmount: number;
  weeklyAmount: number;
  receiptCount: number;
  freeActionCount: number;
  categoryStats: CategoryStats[];
  buildings: BuildingView[];
  cityType: string;
  title: string;
  level: number;
  population: number;
  budgetRemaining: number;
  budgetRatio: number;
  budgetMood: "orderly" | "balanced" | "busy";
  streakDays: number;
  residentComment: string;
  monthlySummary: string;
  unlockedAreas: string[];
  badges: string[];
}

export interface ParsedReceipt {
  storeName: string;
  date: string;
  time: string;
  totalAmount: number;
  taxAmount: number;
  paymentMethod: string;
  items: ReceiptItem[];
  categoryId: CategoryId;
}
