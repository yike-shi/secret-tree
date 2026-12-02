-- =====================================================================
-- Secrets Under the Tree · Supabase setup
-- Run this whole file once in: Supabase dashboard → SQL Editor → New query → Run
--
-- Security model
--   * The browser can NEVER read the tables directly (RLS on, no policies).
--   * Everything goes through the functions below, which decide what to reveal.
--   * Before Christmas, nobody (not even the owner) can read message text:
--     the database itself refuses. Only names + ornaments are visible.
--   * The owner proves ownership with a secret key; only its SHA-256 hash is stored.
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.trees (
  id             text primary key,
  nickname       text not null check (char_length(nickname) between 1 and 24),
  color          text not null check (color in ('blue','green','pink','lavender')),
  tz             text not null default 'UTC',
  owner_key_hash text not null,
  created_at     timestamptz not null default now()
);

create table if not exists public.messages (
  id         bigint generated always as identity primary key,
  tree_id    text not null references public.trees(id) on delete cascade,
  author     text not null check (char_length(author) between 1 and 24),
  ornament   text not null check (ornament in ('snowman','globe','candy','bell','stocking','reindeer','gift','cane','ginger','bauble')),
  body       text not null check (char_length(body) between 1 and 300),
  pos_x      real check (pos_x between 0 and 1),   -- where the friend dragged the ornament
  pos_y      real check (pos_y between 0 and 1),   -- (fractions of the tree image)
  created_at timestamptz not null default now()
);
create index if not exists messages_tree_idx on public.messages (tree_id, id);

alter table public.trees    enable row level security;
alter table public.messages enable row level security;
revoke all on table public.trees, public.messages from anon, authenticated;

-- Christmas Day (00:00) in the owner's own time zone, in the year the tree was planted
create or replace function public.tree_unlock_at(p_created timestamptz, p_tz text)
returns timestamptz language sql stable as $$
  select (make_date(extract(year from (p_created at time zone p_tz))::int, 12, 25)::timestamp) at time zone p_tz
$$;

-- ---------------------------------------------------------------------
-- create_tree: returns {id, key}. The key is shown once, then only its hash is kept.
-- ---------------------------------------------------------------------
create or replace function public.create_tree(p_nickname text, p_color text, p_tz text default 'UTC')
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_id text; v_key text; v_tz text;
begin
  p_nickname := btrim(coalesce(p_nickname, ''));
  if char_length(p_nickname) < 1 or char_length(p_nickname) > 24 then
    raise exception 'Please choose a nickname (1–24 characters)';
  end if;
  v_tz := case when exists (select 1 from pg_timezone_names where name = p_tz) then p_tz else 'UTC' end;
  v_key := encode(gen_random_bytes(18), 'hex');
  loop
    v_id := lower(substr(translate(encode(gen_random_bytes(12), 'base64'), '+/=', 'xyz'), 1, 10));
    exit when not exists (select 1 from trees where id = v_id);
  end loop;
  insert into trees (id, nickname, color, tz, owner_key_hash)
  values (v_id, p_nickname, p_color, v_tz, encode(digest(v_key, 'sha256'), 'hex'));
  return json_build_object('id', v_id, 'key', v_key);
end $$;

-- ---------------------------------------------------------------------
-- get_tree: public info + ornaments (NO message text)
-- ---------------------------------------------------------------------
create or replace function public.get_tree(p_id text, p_key text default null)
returns json language plpgsql stable security definer set search_path = public, extensions as $$
declare t trees; v_unlock timestamptz;
begin
  select * into t from trees where id = p_id;
  if not found then return null; end if;
  v_unlock := tree_unlock_at(t.created_at, t.tz);
  return json_build_object(
    'id', t.id, 'nickname', t.nickname, 'color', t.color,
    'unlock_at', v_unlock, 'unlocked', now() >= v_unlock,
    'is_owner', p_key is not null and t.owner_key_hash = encode(digest(p_key, 'sha256'), 'hex'),
    'count', (select count(*) from messages where tree_id = t.id),
    'ornaments', coalesce((select json_agg(json_build_object('id', m.id, 'author', m.author, 'ornament', m.ornament, 'x', m.pos_x, 'y', m.pos_y) order by m.id)
                           from messages m where m.tree_id = t.id), '[]'::json)
  );
end $$;

-- ---------------------------------------------------------------------
-- add_message: anyone with the link can hang a wish
-- ---------------------------------------------------------------------
drop function if exists public.add_message(text, text, text, text);
create or replace function public.add_message(p_tree text, p_author text, p_ornament text, p_body text,
                                              p_x real default null, p_y real default null)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_id bigint;
begin
  if not exists (select 1 from trees where id = p_tree) then raise exception 'Tree not found'; end if;
  if (select count(*) from messages where tree_id = p_tree) >= 280 then
    raise exception 'This tree is full of wishes already 🎄';
  end if;
  -- gentle flood guard: at most 40 new letters per tree every 10 minutes
  if (select count(*) from messages where tree_id = p_tree and created_at > now() - interval '10 minutes') >= 40 then
    raise exception 'So many wishes at once! Please try again in a few minutes 🎄';
  end if;
  p_author := btrim(coalesce(p_author, '')); p_body := btrim(coalesce(p_body, ''));
  if char_length(p_author) < 1 or char_length(p_author) > 24 then raise exception 'Please add your name'; end if;
  if char_length(p_body) < 1 or char_length(p_body) > 300 then raise exception 'Message must be 1–300 characters'; end if;
  if p_x is not null and (p_x < 0 or p_x > 1) then p_x := null; end if;
  if p_y is not null and (p_y < 0 or p_y > 1) then p_y := null; end if;
  insert into messages (tree_id, author, ornament, body, pos_x, pos_y) values (p_tree, p_author, p_ornament, p_body, p_x, p_y)
  returning id into v_id;
  return json_build_object('id', v_id);
end $$;

-- ---------------------------------------------------------------------
-- read_messages: owner only, and only from Christmas Day on
-- ---------------------------------------------------------------------
create or replace function public.read_messages(p_tree text, p_key text)
returns json language plpgsql stable security definer set search_path = public, extensions as $$
declare t trees;
begin
  select * into t from trees where id = p_tree;
  if not found or p_key is null or t.owner_key_hash <> encode(digest(p_key, 'sha256'), 'hex') then
    raise exception 'Only the tree owner can open letters';
  end if;
  if now() < tree_unlock_at(t.created_at, t.tz) then
    raise exception 'Still sealed until Christmas 🔒';
  end if;
  return coalesce((select json_agg(json_build_object('id', m.id, 'author', m.author, 'ornament', m.ornament,
                                                     'body', m.body, 'created_at', m.created_at) order by m.id)
                   from messages m where m.tree_id = t.id), '[]'::json);
end $$;

-- ---------------------------------------------------------------------
-- delete_message: the owner can remove a letter (e.g. an unkind one)
-- ---------------------------------------------------------------------
create or replace function public.delete_message(p_tree text, p_key text, p_id bigint)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare t trees;
begin
  select * into t from trees where id = p_tree;
  if not found or p_key is null or t.owner_key_hash <> encode(digest(p_key, 'sha256'), 'hex') then
    raise exception 'Only the tree owner can remove letters';
  end if;
  delete from messages where id = p_id and tree_id = p_tree;
  return json_build_object('ok', true);
end $$;

-- ---------------------------------------------------------------------
-- Visit counter: one row per (day, page, source) with a count.
-- No IP, no device, nothing that identifies a person.
-- page: home | own_tree | friend_tree    ref: where they came from (igbio, igstory, instagram, direct, ...)
-- ---------------------------------------------------------------------
create table if not exists public.visits (
  day  date    not null default current_date,
  page text    not null check (page in ('home','own_tree','friend_tree')),
  ref  text    not null check (ref ~ '^[a-z0-9._-]{1,40}$'),
  n    integer not null default 0,
  primary key (day, page, ref)
);
alter table public.visits enable row level security;
revoke all on table public.visits from anon, authenticated;

create or replace function public.log_visit(p_page text, p_ref text)
returns void language plpgsql security definer set search_path = public as $$
declare v_ref text := left(regexp_replace(lower(coalesce(p_ref, '')), '[^a-z0-9._-]', '', 'g'), 40);
begin
  if p_page not in ('home','own_tree','friend_tree') then return; end if;
  if v_ref = '' then v_ref := 'direct'; end if;
  insert into visits (day, page, ref, n) values (current_date, p_page, v_ref, 1)
  on conflict (day, page, ref) do update set n = visits.n + 1;
end $$;

-- Only these functions are callable from the browser
revoke execute on function public.create_tree(text, text, text), public.get_tree(text, text),
  public.add_message(text, text, text, text, real, real), public.read_messages(text, text),
  public.delete_message(text, text, bigint), public.log_visit(text, text), public.tree_unlock_at(timestamptz, text) from public;
grant execute on function public.create_tree(text, text, text), public.get_tree(text, text),
  public.add_message(text, text, text, text, real, real), public.read_messages(text, text),
  public.delete_message(text, text, bigint), public.log_visit(text, text) to anon, authenticated;
grant execute on function public.tree_unlock_at(timestamptz, text) to postgres, service_role;

-- =====================================================================
-- Handy queries for checking your numbers (run them in the SQL Editor)
-- =====================================================================
-- Visits per day and page:
--   select day, page, sum(n) as visits from visits group by 1, 2 order by 1 desc, 2;
-- Where people came from:
--   select ref, page, sum(n) as visits from visits group by 1, 2 order by 3 desc;
