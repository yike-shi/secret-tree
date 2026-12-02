# Secrets Under the Tree 🎄

Plant a watercolor-style Christmas tree, share the link, and let your friends hang secret wishes on it.
Every letter stays sealed until **Christmas Day**, then you open them one by one, envelope by envelope.

- 4 tree colors: Misty Blue, Pine Green, Sakura Pink, Lavender
- Watercolor-style art: each tree color comes with its own 6 matching ornaments (`assets/`, WebP)
- Letters locked **server-side** until Dec 25 (in the owner's time zone), so no peeking with DevTools
- Friends drag their ornament to any spot on the tree
- Envelope-opening animation with confetti
- When a tree is full (16 ornaments), letters continue on the next tree (swipe or arrows)
- Countdown, falling snow, optional background music and two small sound effects
- One-tap 9:16 share card for Instagram stories
- No sign-up: the owner gets a secret key link instead of a password
- One `index.html` + an `assets/` folder, no build step, no tracking

## Try it locally (demo mode)

Just open `index.html` in a browser. With no Supabase config, it runs in **demo mode**:
trees are saved in your browser only (handy for testing and recording videos).

Demo mode has a **🧪 Try every feature** panel (bottom left): sample letters, friend view, Christmas preview, share card, sounds, reset.

On the live site, open `…/?demo=1` to get demo mode back (handy for filming); `…/?demo=0` switches it off.

## Go live (free)

### 1. Supabase (database)
1. Create a free project at [supabase.com](https://supabase.com).
2. Open **SQL Editor → New query**, paste the whole of `supabase.sql`, click **Run**.
3. Go to **Project Settings → API** (or **API Keys**) and copy:
   - the **Project URL** (`https://xxxx.supabase.co`)
   - the **anon / publishable** key (safe to put in the page: the tables are locked, only the functions are callable)
4. Paste both into the `CONFIG` block at the top of the `<script>` in `index.html`.

> Never put the `service_role` / secret key in the page.

### 2. Cloudflare Workers (hosting)
1. In the Cloudflare dashboard: **Workers & Pages → Create → upload your static files**, and drop in the folder with `index.html` and `assets/`.
2. Every update: **Deploy a new version** and upload the **whole folder** again.
3. Live site: [mylittletree.christmass.workers.dev](https://mylittletree.christmass.workers.dev/)

## How it works

| Function | Who | What it returns |
|---|---|---|
| `create_tree` | anyone | new tree id + secret owner key (only its hash is stored) |
| `get_tree` | anyone | name, color, count, ornaments + author names. **No message text** |
| `add_message` | anyone with the link | adds a wish (max 300 chars, 280 per tree) |
| `read_messages` | owner key only, **from Dec 25** | full letters |
| `delete_message` | owner key only | removes one letter |

Share link: `…/?t=<id>` · Secret owner link: `…/?t=<id>&k=<key>` (also remembered in the owner's browser).

## Visit counter
The live site counts page opens per day (`home`, `own_tree`, `friend_tree`) and where people came from, with no personal data: just a number per day / page / source in the `visits` table.
Add `?ref=…` to the links you post (`?ref=igbio`, `?ref=igstory`, `?ref=tt`, `?ref=xhs`); without it the source is the referring site or `direct`.
The queries to read the numbers are at the end of `supabase.sql`.

## Credits
Background music: "Christmas" by leberch (Pixabay).

## License
MIT
