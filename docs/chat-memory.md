# Chat memory

Choose Lightweight and save a model in Settings. Open **Chat memory** below the chat composer. It starts **Off**.

- **Manual** sends up to 12 notes you save to the selected model in regular web chats. Each note can be up to 200 characters.
- **Automatic** also learns short, standalone English preferences from your messages after a successful turn. Try “I prefer short answers” or “My time zone is Eastern.” A new statement about the same named field replaces the earlier one. Free-form preferences can coexist. When all 12 slots are full, forget a note to make space.
- **Off** stops automatic learning and recall. It keeps your notes so you can turn them back on later. A model switch starts a separate set of notes. To manage older notes, select their original model.

Use **Saved to memory** to inspect what changed and follow **From chat** to the source. You can edit or forget a note, forget all notes, or reset only the recent conversation. Resetting context preserves saved notes. Editing or forgetting a note also resets recent context to prevent older messages from bringing it back.

Memory uses local pattern matching. There is no separate inference call. Automatic learning ignores model responses, files and tool outputs. It can miss a preference or save an unintended one. Use Manual for precise control.

Notes and previous chats are stored in the workspace database. Keep sensitive information out of both. Changing a note does not change a request already sent, remove the original chat from Recent runs or delete provider-side records. Ordinary chat includes up to 12 recent turns even with memory off. The project files under memory/ are independent shared files available only with project permission. This feature does not grant agents new actions or apply to automated jobs, subagents, other harnesses or Build.
