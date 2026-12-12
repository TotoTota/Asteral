export function SeatPicker({ seats }: { seats: number }) {
  return <input type="number" min={1} value={seats} />;
}
