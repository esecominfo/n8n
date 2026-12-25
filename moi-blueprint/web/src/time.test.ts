import { describe, expect, it } from 'vitest';
import { addDays, caDay, caTime, fromCaInput, mondayOf, toCaInput } from './time';

describe('California time', () => {
  it('converts winter wall time (PST, UTC-8)', () => {
    expect(fromCaInput('2026-12-30T10:00')).toBe('2026-12-30T18:00:00.000Z');
    expect(toCaInput('2026-12-30T18:00:00Z')).toBe('2026-12-30T10:00');
  });

  it('converts summer wall time (PDT, UTC-7)', () => {
    expect(fromCaInput('2026-07-04T09:30')).toBe('2026-07-04T16:30:00.000Z');
    expect(toCaInput('2026-07-04T16:30:00Z')).toBe('2026-07-04T09:30');
  });

  it('keeps the California day even when Vietnam is already on the next day', () => {
    // 2026-12-31 07:00 in Vietnam is still 2026-12-30 16:00 in California.
    expect(caDay('2026-12-31T00:00:00Z')).toBe('2026-12-30');
    expect(caTime('2026-12-31T00:00:00Z')).toBe('16:00');
  });

  it('round-trips', () => {
    for (const v of ['2026-03-08T03:30', '2026-11-01T01:30', '2027-01-15T23:59']) {
      const iso = fromCaInput(v);
      expect(iso).not.toBeNull();
      expect(toCaInput(fromCaInput(toCaInput(iso))!)).toBe(toCaInput(iso));
    }
  });

  it('rejects empty input', () => {
    expect(fromCaInput('')).toBeNull();
    expect(toCaInput(null)).toBe('');
  });
});

describe('weeks', () => {
  it('finds Monday', () => {
    expect(mondayOf('2026-12-25')).toBe('2026-12-21');
    expect(mondayOf('2026-12-21')).toBe('2026-12-21');
    expect(mondayOf('2026-12-27')).toBe('2026-12-21');
  });

  it('adds days across months', () => {
    expect(addDays('2026-12-28', 7)).toBe('2027-01-04');
  });
});
