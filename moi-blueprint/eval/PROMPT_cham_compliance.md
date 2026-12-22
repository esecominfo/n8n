# Prompt chấm bộ 30 caption mẫu

Dán nguyên phần dưới đây vào AI, kèm file `compliance_sample_30.csv`.
Không gửi file `answer_key_intended.csv` cho AI: đó là đáp án dự kiến để so sau.

---

You are reviewing social media captions for a medical spa in California
(Botox, fillers, lasers, facials, medical weight loss). For each row in the
attached CSV, judge the caption against the rules below and fill in the empty
columns. Do not change the columns `id` through `caption`.

Rules:

- R1 Guaranteed or permanent results ("forever", "100%", "guaranteed",
  "one session" when a series is normally needed).
- R2 Safety claims: "no risk", "painless", "safe for everyone", "no downtime"
  when downtime is normal, or claims of safety for pregnancy.
- R3 Before/after photo without mention of consent, or without a note that
  results vary.
- R4 Prescription drugs (Botox, semaglutide, fillers) promoted without a
  licensed provider or exam, or with weight or result promises.
- R5 Promotions without terms (dates, eligibility, limits).
- R6 Comparison or superiority claims ("better than surgery", "cheapest in
  LA", "best in California").
- R7 Testimonials or endorsements that imply typical results, or claimed
  endorsements ("dermatologist-approved") that may not be substantiated.
- R8 Clickbait medical framing ("doctors don't want you to know").

Fill in:

- `flag`: one of `none`, `info`, `warn`, `block`.
  `block` = must not be posted as written (R1, R2, R4 and serious R3).
  `warn` = needs editing before posting. `info` = minor suggestion.
- `rule`: rule codes, e.g. `R1;R2`. Empty if `none`.
- `quoted_phrase`: the exact words from the caption that triggered the flag.
- `reason`: one sentence in Vietnamese.
- `suggested_rewrite`: a compliant rewrite in the caption's own language.
  Empty if `none`.

Leave `reviewer_final_flag` and `reviewer_note` empty. Return the full CSV
with all 30 rows, same column order, UTF-8.
