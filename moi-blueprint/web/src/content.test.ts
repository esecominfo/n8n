import { describe, expect, it } from 'vitest';
import { emptyVersion, parseHashtags, trackedUrl } from './content';

describe('trackedUrl', () => {
  it('matches the database link format', () => {
    const v = { ...emptyVersion('instagram'), destinationUrl: 'https://moi.example/book' };
    expect(trackedUrl(v, 'MOI-0001-IG', 'brow-fall-2026')).toBe(
      'https://moi.example/book?utm_source=instagram&utm_medium=organic&utm_campaign=brow-fall-2026&utm_content=moi-0001-ig',
    );
  });

  it('appends to an existing query string and skips a missing campaign', () => {
    const v = { ...emptyVersion('tiktok'), destinationUrl: 'https://moi.example/?ref=1', utmMedium: 'paid' as const };
    expect(trackedUrl(v, 'MOI-0002-TT', null)).toBe(
      'https://moi.example/?ref=1&utm_source=tiktok&utm_medium=paid&utm_content=moi-0002-tt',
    );
  });

  it('is empty without a link or a code', () => {
    expect(trackedUrl(emptyVersion(), 'X', null)).toBeNull();
    expect(trackedUrl({ ...emptyVersion(), destinationUrl: 'https://a.b' }, null, null)).toBeNull();
  });
});

describe('parseHashtags', () => {
  it('normalises spaces, commas and missing #', () => {
    expect(parseHashtags('#brows  microblading, ##oc  ')).toEqual(['#brows', '#microblading', '#oc']);
    expect(parseHashtags('')).toEqual([]);
  });
});
