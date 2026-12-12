// Prices shown in the customer portal. Discounts are fractions of the list price.
export const ANNUAL_DISCOUNT = 0.15;

export const PLANS = {
  starter: { seatPrice: 9, minSeats: 1, discount: 0 },
  team: { seatPrice: 19, minSeats: 5, discount: 0 },
  partner: { seatPrice: 19, minSeats: 5, discount: 0.15 },
  enterprise: { seatPrice: 39, minSeats: 50, discount: 0.12 },
} as const;

export type PlanId = keyof typeof PLANS;

export function monthlyTotal(plan: PlanId, seats: number): number {
  const p = PLANS[plan];
  return Math.round(p.seatPrice * Math.max(seats, p.minSeats) * (1 - p.discount) * 100) / 100;
}
