// All posting times are shown and entered in California time, whatever the viewer's own clock.
export const CA_TZ = 'America/Los_Angeles';

interface Parts {
  year: number;
  month: number;
  day: number;
  hour: number;
  minute: number;
}

function partsIn(date: Date, timeZone: string): Parts {
  const fmt = new Intl.DateTimeFormat('en-US', {
    timeZone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  });
  const get = (type: string) => Number(fmt.formatToParts(date).find((p) => p.type === type)?.value);
  return { year: get('year'), month: get('month'), day: get('day'), hour: get('hour'), minute: get('minute') };
}

const pad = (n: number) => String(n).padStart(2, '0');

/** ISO instant → "YYYY-MM-DDTHH:mm" wall time in California, for <input type="datetime-local">. */
export function toCaInput(iso: string | null): string {
  if (!iso) return '';
  const p = partsIn(new Date(iso), CA_TZ);
  return `${p.year}-${pad(p.month)}-${pad(p.day)}T${pad(p.hour)}:${pad(p.minute)}`;
}

/** "YYYY-MM-DDTHH:mm" wall time in California → ISO instant (UTC). Empty → null. */
export function fromCaInput(value: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(value);
  if (!m) return null;
  const [y, mo, d, h, mi] = m.slice(1).map(Number);
  const wallAsUtc = Date.UTC(y, mo - 1, d, h, mi);
  // Offset of California at that moment; a second pass settles DST edges.
  let guess = wallAsUtc;
  for (let i = 0; i < 2; i++) {
    const p = partsIn(new Date(guess), CA_TZ);
    const shown = Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute);
    guess += wallAsUtc - shown;
  }
  return new Date(guess).toISOString();
}

/** Calendar day "YYYY-MM-DD" in California for an instant. */
export function caDay(iso: string): string {
  return toCaInput(iso).slice(0, 10);
}

/** "HH:mm" in California. */
export function caTime(iso: string): string {
  return toCaInput(iso).slice(11, 16);
}

/** Monday (YYYY-MM-DD) of the California week that contains the given day. */
export function mondayOf(day: string): string {
  const [y, m, d] = day.split('-').map(Number);
  const date = new Date(Date.UTC(y, m - 1, d));
  const weekday = (date.getUTCDay() + 6) % 7; // Monday = 0
  date.setUTCDate(date.getUTCDate() - weekday);
  return date.toISOString().slice(0, 10);
}

export function addDays(day: string, n: number): string {
  const [y, m, d] = day.split('-').map(Number);
  const date = new Date(Date.UTC(y, m - 1, d + n));
  return date.toISOString().slice(0, 10);
}

/** Start of a California day as an ISO instant. */
export function caDayStart(day: string): string {
  return fromCaInput(`${day}T00:00`) ?? `${day}T00:00:00Z`;
}

export function todayCa(): string {
  return caDay(new Date().toISOString());
}
