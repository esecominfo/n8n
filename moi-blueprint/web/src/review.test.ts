import { describe, expect, it } from 'vitest';
import { decisionsFor, friendlyDecisionError, waitingOn, type ReviewItem } from './review';

const base: ReviewItem = {
  versionId: 'v', itemId: 'i', itemCode: 'MOI-0001', title: 't', keyMessage: '', cta: '',
  requiresMedicalReview: true, ownerId: null, platform: 'instagram', language: 'en', trackingCode: 'MOI-0001-IG',
  caption: '', hashtags: [], trackedUrl: null, plannedAt: null, status: 'review', revision: 1, updatedAt: '',
  marketing: 'pending', marketingReason: null, medical: 'pending', medicalReason: null, compliance: null,
};

describe('decisionsFor', () => {
  it('gives owner both decisions', () => {
    expect(decisionsFor(['owner'], base)).toEqual(['marketing', 'medical']);
  });
  it('gives manager marketing only and reviewer medical only', () => {
    expect(decisionsFor(['manager'], base)).toEqual(['marketing']);
    expect(decisionsFor(['medical_reviewer'], base)).toEqual(['medical']);
  });
  it('gives reviewer nothing when no medical review is needed', () => {
    expect(decisionsFor(['medical_reviewer'], { ...base, requiresMedicalReview: false })).toEqual([]);
  });
  it('gives creators nothing and nothing once decided', () => {
    expect(decisionsFor(['creator'], base)).toEqual([]);
    expect(decisionsFor(['owner'], { ...base, status: 'approved' })).toEqual([]);
  });
});

describe('waitingOn', () => {
  it('lists missing approvals', () => {
    expect(waitingOn(base)).toEqual(['duyệt marketing', 'duyệt y khoa']);
    expect(waitingOn({ ...base, marketing: 'approved' })).toEqual(['duyệt y khoa']);
    expect(waitingOn({ ...base, marketing: 'approved', requiresMedicalReview: false })).toEqual([]);
  });
});

describe('friendlyDecisionError', () => {
  it('translates known errors and keeps unknown ones', () => {
    expect(friendlyDecisionError('A reason is required to send a post back')).toBe('Cần ghi lý do khi trả lại bài.');
    expect(friendlyDecisionError('boom')).toBe('boom');
  });
});
