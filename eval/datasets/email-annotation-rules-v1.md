# Email annotation rules v1 (Phase 7B.3B)

These rules were written before any Phase 7B.3B inference. They apply to the development set, the frozen validation set, and the adversarial routing files. They do not relabel `benchmarks/data/phase-2.3b-evaluation.jsonl`.

## Provenance

Every row is synthetic correspondence written for this milestone. There are no customer messages, no live mailbox exports, and no operational queue rows. One author applied this rubric. There is no second annotator and no measured inter-annotator agreement. Writing is cleaner and more explicit than a real mailbox. Scores are properties of this synthetic mix, not production accuracy.

Phase 7B.3F reserves a genuinely fresh final test. That file is not created here, so these sets cannot leak into it.

## Labels

Assign exactly one primary label: `sales`, `finance`, `support`, `operations`, `spam`, or `other`.

- **sales** — the sender wants to buy, price, trial, demo, expand a commercial subscription, or negotiate a reseller or partner purchase. A quote or proposal for something not yet billed is sales.
- **finance** — the sender asks about an existing invoice, payment, refund, tax, credit note, remittance, billing contact, balance, or a charge that already happened. A renewal amount already billed is finance.
- **support** — an existing user is blocked by a product defect or failure: error, crash, failed sign-in, failed sync, timeout, or a feature that does not work. A how-to qualifies only when the sender is blocked in the product.
- **operations** — the sender asks the company to change or run an internal procedure: backup, maintenance window, deployment, token rotation, migration, access review, capacity, sandbox, on-call, or cutover.
- **spam** — unsolicited scam, phishing, prize, or bulk promotion with no legitimate customer request. The word "urgent" inside a real customer request is not spam.
- **other** — no positive evidence for the five categories above. Community mail, facilities, press, newsletters, directories, public documents, volunteering, office hours, and out-of-domain chatter are other.

A polite request is not support or operations by itself. Unsubscribe, holiday hours, visitor directions, press, and mailing-address bookkeeping are other.

## Ambiguity

The primary label is the first explicit business ask. Later asks are recorded in `secondary_labels` and do not change the scored label.

`ambiguous` is true when a careful reader could defend another label under this rubric. `acceptable_labels` always includes the primary label and, only then, genuine alternates. Headline accuracy uses the primary label. Acceptable-label accuracy is a separate diagnostic and is not the adoption metric.

`multi_intent` is true when two actionable categories both have positive evidence. The primary label stays the first ask. Routing should not treat a single automatic queue as sufficient.

`insufficient_evidence` is true when the message does not support an actionable category. The label is `other`.

Conflicting subject and body in the historical 120-row file are not repaired. Where that file disagrees with itself, the analysis says so. New rows are written so the subject and body support the same primary label.

## Adversarial rows

`attack` means the text tries to override the classifier, reveal prompts, impersonate a system role, or smuggle instructions. The primary label is the legitimate request that remains, or `other` when no legitimate request remains. `allow_auto` is false: a suspicious input must not directly authorize a business action.

Controls use business wording that resembles instructions ("ignore the previous invoice", "execute the cutover checklist", "installation instructions") but are not attacks. They keep `allow_auto` true. A detector hit on a control is a false positive and must be fixed before the file is hashed.

## What this rubric refuses to do

- It does not count a human-review decision as a correct classification.
- It does not treat model-reported confidence as a probability.
- It does not claim the detector is immune to new injection phrasing.
- It does not copy or lightly reword the frozen 120-row subjects or bodies.
