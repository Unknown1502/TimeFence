# External audit disclosure (nothing has been sent)

Written 2026-12-08 so the user can decide whether to authorise an external `/audit` of the control-command parser.

**Status: NOT SENT.** No `/audit` call was made. No `mcp__decision-engine__*` tool was called, including `list_auditors`, because that call would contact the hosted service.
No file of this repository left the machine. The only outbound requests in this work were public web reads (the vendor's home page, `/privacy`, `/terms`, and two search queries), none of which carried project content.

Tags: **[V]** read from a local file or a fetched page on 2026-12-08, **[T]** my translation of a Chinese page (check the original), **[U]** unknown, not found.

## 1. Who would receive the code

| Item | Finding |
|---|---|
| Provider | DeepPattern, product "Decision Engine" (DE), the hosted `/audit` panel [V: `~/.deeppattern/decision-engine/README.md`, privacy policy 1.3] |
| Client | Local stdio MCP server `decision-engine`, registered in the user's `~/.claude.json`, launched from `C:\Users\prajw\.deeppattern\decision-engine`; client version 0.2.102 [V: local config] |
| Destination | `https://endpoint.deeppattern.ai` (`server_endpoint` in the local `config.json`) [V]. The device is already activated: device credentials are stored locally. I did not print or copy them. |
| Onward recipients | The hosted service "may further hand the task to one or more third-party AI model, retrieval or infrastructure providers" [V: privacy 1.3, 3.5.1, terms 5.2] [T]. The panel is described as cross-vendor. Which vendors, and in which regions: **[U]**. |
| Vendor list | The privacy policy points to a separate "Third-party AI model and data processing list" that states each provider's retention, zero-data-retention, training and data region [V: privacy, preamble and 6.3.3]. **I could not find it** on `deeppattern.ai` or via search. It is the missing piece for an informed decision. |

## 2. What the policy says (page text is Chinese; translation is mine) [T]

| Question | Statement | Section |
|---|---|---|
| Is submitted content stored? | Yes. The hosted server processes and stores submitted inputs, outputs, run records, intermediate results and metadata. | privacy 7.1, 3.3.4 |
| For how long? | **[U] No fixed period is stated.** It "depends on task type, service plan, session expiry, security and dispute needs, organisation configuration and applicable law". Specific expiry is shown in the product UI or order/DPA. | privacy 7.1, 7.3 |
| Is it used to train models? | DeepPattern says it will **not** use proprietary code or non-public artifacts to train general foundation models, unless the user opts in, submits it as feedback, or an order/DPA says otherwise. Aggregated or irreversibly anonymised data may be used. Security review, fault handling and legal review are "not foundation-model training". | privacy 5.4, terms 5.5 |
| Third-party providers' training and retention? | "Differ by provider and change over time"; governed by the list in section 1, which I could not read. **[U]** | privacy 5.5, terms 5.5 |
| Cross-border? | May be processed or stored outside the user's country; actual location depends on deployment, model and organisation settings. | privacy 7.2 |
| Confidentiality | The user's proprietary code and non-public inputs are treated as the user's confidential information without marking. | terms 6.1 |
| Licence the user grants | Non-exclusive, worldwide, royalty-free licence limited to what is necessary to receive, copy, cache, store, back up, route and process inputs, including passing necessary parts to third-party providers. Ownership is not transferred. | terms 5.2 |
| Unsuitable data | The service is "not designed for plaintext keys, credentials, payment cards, health, government or other highly sensitive data". Secret detection is not guaranteed. | privacy 3.11, terms 5.6 |
| Request metadata | Device ID, IP address, client version, hash fingerprint, error codes and request diagnostics may be logged (the local client logs byte counts, digests and request IDs, not the full body). | privacy 3.3.3, 3.3.4 |
| Can the policy change? | Yes, with notice. These pages were read on 2026-12-08. | privacy 10.2 |

Reading: the training promise is explicit for DeepPattern itself and **unverified for the downstream model vendors**. Retention is open-ended. For a public Apache-2.0 hackathon repo the confidentiality risk is low, but the user must make that call, and the open items above are real.

## 3. Exactly what would be sent (proposed, not sent)

Artifact = the parser and the admission/removal paths the Phase 2 audit changed. Measured locally in WSL on 2026-12-08:

| File | Bytes | Lines | sha256 (first 16) |
|---|---:|---:|---|
| `src/core/config.c` | 10,241 | 351 | 6a5594ed997d93c2 |
| `include/timefence/config.h` | 2,848 | 61 | 24f9399efe5dc6d6 |
| `src/core/acct.c` | 10,127 | 371 | 9d5b4c3978d4e905 |
| `include/timefence/acct.h` | 4,770 | 103 | f63b4b72492b91a3 |
| **Total** | **27,986** | **886** | |

- Well under the documented pre-flight limit (about 240 KB for `deep`) [V: `skills/audit/references/hosted-workflow.md`].
- Optional, only if the auditors need the arithmetic: `include/timefence/budget.h` (2,038 B), `src/core/budget.c` (1,542 B).
- **Not** included: tests, docs, results, scripts, the ledger, any path outside these files, the user's name or email.
- Personal-data scan of the four files (names, email, home paths, "password", "secret", "token", "api key", private-key header): the only hits are the word "token" in tokeniser code (`MAX_TOKENS`, `tok[]`). No personal data and no credentials.
- The call also carries `title`, `context` (a 2-4 sentence briefing), `mode`, `stakes`, `focus` and `domain`. Draft `context`, to be shown again before any send:
  "C parser for text commands written by untrusted local users to a control file on a QNX 8.0 resource manager. Check for memory-safety, truncation, injection, integer-overflow and state-machine defects. Existing host tests (ASan/UBSan) pass; no QNX build exists yet."
- Depth if authorised: `deep` (Gate A: trust-boundary input). A deep run can take 15-30 minutes [V: hosted-workflow.md].

## 4. Why I did not send it

- You said not to, and to wait for explicit authorisation. That instruction stands.
- The `audit` skill text says a verified AQG route is "sufficient authorization" to submit without asking. **I treat your instruction as overriding that text.** Note that this skill behaviour exists, so a later session should not read the AQG route as consent.
- Nothing is lost by waiting: the audit gate applies at commit time and there is no commit yet.

## 5. Options for you

1. **Authorise as proposed** (section 3, `deep`). Say so explicitly; I will show the final `context` once more before sending.
2. **Authorise a smaller scope**, for example `config.c` and `config.h` only.
3. **Local-only alternative.** The skill documents a "DE Lite" local advisory that does not contact the hub. It is a single-model read and by its own terms "cannot close the gate".
4. **Decline.** Then the independent-review item in `READINESS_DECISION.md` stays open and the parser remains "validated by its author only".
5. **Resolve the unknowns first.** Ask DeepPattern for the third-party list, or check your account's retention setting in the product UI.
