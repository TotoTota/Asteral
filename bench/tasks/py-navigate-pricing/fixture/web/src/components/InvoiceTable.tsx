export function InvoiceTable({ rows }: { rows: { id: string; total: number }[] }) {
  return <table>{rows.map((r) => <tr key={r.id}><td>{r.id}</td><td>{r.total}</td></tr>)}</table>;
}
