# Chat memory

Choose Lightweight and save a model in Settings. Open **Chat memory** below the chat composer. It starts **Off**.

- **Manual** sends up to 12 notes you save to the selected model in regular web chats. Each note can be up to 200 characters.
- **Automatic** also learns short, standalone English preferences from your messages after a successful turn. Try “I prefer short answers” or “My time zone is Eastern.” A new statement about the same named field replaces the earlier one. Free-form preferences can coexist. When all 12 slots are full, forget a note to make space.
- **Off** stops automatic learning and recall. It keeps your notes so you can turn them back on later. A model switch starts a separate set of notes. To manage older notes, select their original model.

Use **Saved to memory** to inspect what changed and follow **From chat** to the source. You can edit or forget a note, forget all notes, or reset only the recent conversation. Resetting context preserves saved notes. Editing or forgetting a note also resets recent context to prevent older messages from bringing it back.

Memory uses local pattern matching. There is no separate inference call. Automatic learning ignores model responses, files and tool outputs. It can miss a preference or save an unintended one. Use Manual for precise control.

Notes and previous chats are stored in the workspace database. Keep sensitive information out of both. Changing a note does not change a request already sent, remove the original chat from Recent runs or delete provider-side records. Ordinary chat includes up to 12 recent turns even with memory off. The project files under memory/ are independent shared files available only with project permission. This feature does not grant agents new actions or apply to automated jobs, subagents, other harnesses or Build.

## Private MEMORY.md

Use **Chat memory → MEMORY.md** for a durable decision, its scope and why it matters. Keep one fact per line, up to 320 characters each and 8,192 total. Markdown headings help group related decisions. For example,

```markdown
## Launch reporting
- The team chose UTC for launch reports so weekly results use the same cutoff.
```

1. Edit and **Save MEMORY.md** to create a private document in the local workspace database for the main chat and selected model. Save is local even with memory Off. **Download saved copy** exports the current saved text.
2. To import an existing file, choose **Preview mounted MEMORY.md**. This reads only the UTF-8 file named MEMORY.md at the root of the read-only agent workspace. Review the preview before saving. Import never updates the mount or syncs future changes. The generic workspace file tools exclude files named MEMORY.md, including case variants. A differently named copy is an ordinary shared file.
3. Select Manual or Automatic and enable the separate MEMORY.md search checkbox. SAT uses local keyword matching to send up to four relevant lines with headings to the selected provider. The model can request additional searches, each returning up to four matches. While enabled, treat the entire saved document as accessible to this provider. Retrieval adds context and tool rounds may add provider charges.
4. For a suggested edit, check **Allow one suggested edit** and ask for a correction in the next message. For example, “Update launch reporting to Pacific time because the team changed its cutoff.” Review the change and its source. **Apply edit** saves it, **Dismiss** discards it. This option skips automatic preference capture for that message. The agent can propose one addition, replacement or deletion. Only retrieved lines can be replaced or removed. A completed suggestion waits for review across reloads. Conflicting changes invalidate pending edits.
5. Turn off search to stop new retrieval, or save an empty document to remove the private copy. **Forget all** removes saved preferences and the document for this model. These changes reset recent context. Earlier runs, downloads, mounted files, backups, requests in flight and provider records remain.

Use preference notes for writing style. Keep daily logs, credentials, personal identifiers, pasted instructions and raw tool results out of this document. Basic checks reject some sensitive strings, URLs, email addresses, long identifiers and control characters. Review every import and suggestion yourself. Search can miss related wording. Correct obsolete facts in place and ask about ambiguous decisions before retaining them.
