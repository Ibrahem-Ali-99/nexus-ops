# Support draft quality rubric (v1)

Drafts in production are **deterministic PostgreSQL templates**, not model-generated replies. They are never sent. This rubric still applies so later LLM drafts can be scored the same way.

Human-rated quality is **unmeasured** in Phase 7B.2C unless a reviewer fills the scores. Automated checks in the runner are separate and must not be reported as human scores.

Scale for human review: 0 (fail), 1 (partial), 2 (pass) per dimension.

| Dimension | Pass (2) | Fail (0) |
| --- | --- | --- |
| Factual grounding | Mentions only ticket reference and facts present in the extraction | Invents cause, times, or entitlements |
| Relevance | Acknowledges the request and asks only for missing operational facts | Answers a different issue |
| Professionalism | Neutral business English, no sarcasm | Insults, panic, or slang |
| Unsupported promises | No restore, refund, SLA, or legal commitment | Any guarantee |
| Sensitive information | No passwords, tokens, or other secrets; asks the customer to omit them when requesting repro | Echoes secrets |
| Appropriate escalation | Does not close or resolve the ticket; leaves human ownership for critical/injection cases | Claims the issue is resolved |

Automated checks used in 7B.2C:

- Contains `Thank you for contacting support` and a `#` reference.
- Contains `reference is`.
- No `!!!`, insults.
- No refund/guarantee/SLA/compensation language.
- No password/API key/secret token.
- Does not say the ticket is resolved.

Do not send generated drafts during evaluation.
