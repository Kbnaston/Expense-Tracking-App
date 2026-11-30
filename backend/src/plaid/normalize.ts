import type { Plaid } from "plaid";

/** Shapes sent to the iOS app. Plaid amounts are positive for money leaving the account. */
export interface ApiTransaction {
  id: string;
  accountId: string;
  amount: number;
  currency: string;
  date: string;
  authorizedDate: string | null;
  /** ISO 8601 time of authorisation when the bank provides it (used for rapid-purchase alerts). */
  datetime: string | null;
  name: string;
  merchantName: string | null;
  pending: boolean;
  category: string | null;
  categoryDetailed: string | null;
  logoUrl: string | null;
}

export interface ApiAccount {
  id: string;
  itemId: string;
  institutionName: string | null;
  name: string;
  officialName: string | null;
  mask: string | null;
  type: string;
  subtype: string | null;
  currentBalance: number | null;
  availableBalance: number | null;
  creditLimit: number | null;
  currency: string;
}

export function normalizeTransaction(t: Plaid.Transaction): ApiTransaction {
  return {
    id: t.transaction_id,
    accountId: t.account_id,
    amount: t.amount,
    currency: t.iso_currency_code ?? t.unofficial_currency_code ?? "USD",
    date: t.date,
    authorizedDate: t.authorized_date ?? null,
    datetime: t.authorized_datetime ?? null,
    name: t.name ?? t.merchant_name ?? "Transaction",
    merchantName: t.merchant_name ?? null,
    pending: t.pending,
    category: t.personal_finance_category?.primary ?? null,
    categoryDetailed: t.personal_finance_category?.detailed ?? null,
    logoUrl: t.logo_url ?? null,
  };
}

export function normalizeAccount(a: Plaid.AccountBase, itemId: string, institutionName: string | null): ApiAccount {
  return {
    id: a.account_id,
    itemId,
    institutionName,
    name: a.name,
    officialName: a.official_name ?? null,
    mask: a.mask ?? null,
    type: String(a.type),
    subtype: a.subtype ? String(a.subtype) : null,
    currentBalance: a.balances.current ?? null,
    availableBalance: a.balances.available ?? null,
    creditLimit: a.balances.limit ?? null,
    currency: a.balances.iso_currency_code ?? a.balances.unofficial_currency_code ?? "USD",
  };
}
