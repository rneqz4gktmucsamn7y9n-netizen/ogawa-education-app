begin;
-- Protected pre-migration snapshot. No credentials or auth password hashes.
create table if not exists public.ogawa_learning_migration_backup(id text primary key,taken_at timestamptz not null default now(),payload jsonb not null);
alter table public.ogawa_learning_migration_backup enable row level security;
revoke all on public.ogawa_learning_migration_backup from anon,authenticated;
insert into public.ogawa_learning_migration_backup(id,payload)
select 'before-learning-v1',jsonb_build_object('staff',coalesce((select jsonb_agg(to_jsonb(s)) from public.ogawa_staff s),'[]'::jsonb),'members',coalesce((select jsonb_agg(to_jsonb(m)) from public.ogawa_members m),'[]'::jsonb),'admins',coalesce((select jsonb_agg(to_jsonb(a)) from public.ogawa_admins a),'[]'::jsonb),'request_access_definition',pg_get_functiondef('public.ogawa_request_access()'::regprocedure)) on conflict do nothing;
-- Additive schema; legacy ogawa_staff / evaluations and memberships are retained.
create table if not exists public.ogawa_stores(id text primary key,name text not null unique);
insert into public.ogawa_stores values('abiko','あびこ店'),('miyakojima','都島店'),('tsuruhashi','鶴橋店'),('nishinakajima','西中島店') on conflict do nothing;
create table if not exists public.ogawa_training_staff(user_id uuid primary key references auth.users(id) on delete cascade,role text not null check(role in('manager','trainer')));
create table if not exists public.ogawa_training_scopes(user_id uuid references public.ogawa_training_staff(user_id) on delete cascade,store_id text references public.ogawa_stores(id),primary key(user_id,store_id));
create table if not exists public.ogawa_enrolment_links(id uuid primary key default gen_random_uuid(),token_hash text not null unique,store_id text not null references public.ogawa_stores(id),issuer uuid references auth.users(id) on delete set null,expires_at timestamptz not null,revoked boolean not null default false);
create table if not exists public.ogawa_learners(user_id uuid primary key references auth.users(id) on delete cascade,name text not null,store_id text not null references public.ogawa_stores(id),legacy_staff_id uuid unique references public.ogawa_staff(id) on delete set null,active boolean not null default true,enrolled_at timestamptz not null default now());
create table if not exists public.ogawa_learning_items(id text primary key default gen_random_uuid()::text,legacy_position integer unique check(legacy_position between 0 and 11),title text not null,category text not null default '基本業務',audience text not null default 'common' check(audience in('employee','parttime','common')),kind text not null default 'course' check(kind in('course','drink','food','prep','plating')),body text not null default '',glass text not null default '',ingredients text not null default '',steps text not null default '',cautions text not null default '',photo_path text not null default '',active boolean not null default true,revision integer not null default 1,retest_revision integer not null default 0,updated_at timestamptz not null default now());
create table if not exists public.ogawa_item_versions(item_id text references public.ogawa_learning_items(id),revision integer,title text not null,category text not null,audience text not null,kind text not null,body text not null,glass text not null,ingredients text not null,steps text not null,cautions text not null,photo_path text not null,active boolean not null,created_at timestamptz not null default now(),primary key(item_id,revision));
create table if not exists public.ogawa_learning_progress(learner_id uuid references public.ogawa_learners(user_id) on delete cascade,item_id text references public.ogawa_learning_items(id),studied_revision integer not null default 0,ack_revision integer not null default 0,submitted_revision integer,status text not null default 'not_started' check(status in('not_started','studied','pending','passed','retry')),passed_revision integer not null default 0,excluded boolean not null default false,primary key(learner_id,item_id));
create table if not exists public.ogawa_learning_events(id uuid primary key default gen_random_uuid(),learner_id uuid references public.ogawa_learners(user_id) on delete cascade,item_id text references public.ogawa_learning_items(id),revision integer not null,action text not null,actor_name text not null default '',actor uuid references auth.users(id) on delete set null,comment text not null default '',created_at timestamptz not null default now());
create table if not exists public.ogawa_store_notes(id uuid primary key default gen_random_uuid(),store_id text references public.ogawa_stores(id),item_id text references public.ogawa_learning_items(id),body text not null,status text not null default 'pending' check(status in('pending','approved','returned','superseded')),author_name text not null default '',reviewer_name text not null default '',author uuid references auth.users(id) on delete set null,reviewer uuid references auth.users(id) on delete set null,reason text not null default '',created_at timestamptz not null default now(),reviewed_at timestamptz);
create unique index if not exists ogawa_one_published_note on public.ogawa_store_notes(store_id,item_id) where status='approved';
create index if not exists ogawa_events_person on public.ogawa_learning_events(learner_id,created_at desc);

create or replace function public.ogawa_training_owner() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.ogawa_admins where user_id=auth.uid())$$;
create or replace function public.ogawa_training_instructor() returns boolean language sql stable security definer set search_path='' as $$select public.ogawa_training_owner() or exists(select 1 from public.ogawa_training_staff where user_id=auth.uid())$$;
create or replace function public.ogawa_training_store(s text) returns boolean language sql stable security definer set search_path='' as $$select public.ogawa_training_owner() or exists(select 1 from public.ogawa_training_scopes where user_id=auth.uid() and store_id=s)$$;
create or replace function public.ogawa_training_learner() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.ogawa_learners l join auth.users u on u.id=l.user_id where l.user_id=auth.uid() and l.active and u.email_confirmed_at is not null)$$;
create or replace function public.ogawa_training_person(p uuid) returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.ogawa_learners l where l.user_id=p and (public.ogawa_training_owner() or (l.active and public.ogawa_training_store(l.store_id))))$$;
create or replace function public.ogawa_learner_route() returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.ogawa_learners where user_id=auth.uid())$$;

create or replace function public.ogawa_event_actor_name() returns trigger language plpgsql security definer set search_path='' as $$begin
 select coalesce(nullif(u.raw_user_meta_data->>'display_name',''),l.name,'店長・育成担当') into new.actor_name from auth.users u left join public.ogawa_learners l on l.user_id=u.id where u.id=new.actor;
 new.actor_name:=coalesce(new.actor_name,'退職者');return new;end $$;
drop trigger if exists ogawa_label_event on public.ogawa_learning_events;
create trigger ogawa_label_event before insert on public.ogawa_learning_events for each row execute function public.ogawa_event_actor_name();
revoke all on function public.ogawa_event_actor_name() from public,anon,authenticated;
create or replace function public.ogawa_note_actor_names() returns trigger language plpgsql security definer set search_path='' as $$begin
 if tg_op='INSERT' then select coalesce(nullif(raw_user_meta_data->>'display_name',''),'店長・育成担当') into new.author_name from auth.users where id=new.author;end if;
 if new.reviewer is not null then select coalesce(nullif(raw_user_meta_data->>'display_name',''),'管理者') into new.reviewer_name from auth.users where id=new.reviewer;end if;
 return new;end $$;
drop trigger if exists ogawa_label_note on public.ogawa_store_notes;
create trigger ogawa_label_note before insert or update on public.ogawa_store_notes for each row execute function public.ogawa_note_actor_names();
revoke all on function public.ogawa_note_actor_names() from public,anon,authenticated;
-- All tables use RLS and SELECT-only client grants. Writes are validated by RPCs.
do $$ declare t text; begin
foreach t in array array['ogawa_stores','ogawa_training_staff','ogawa_training_scopes','ogawa_enrolment_links','ogawa_learners','ogawa_learning_items','ogawa_item_versions','ogawa_learning_progress','ogawa_learning_events','ogawa_store_notes'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from anon, authenticated',t);
 if t<>'ogawa_enrolment_links' then execute format('grant select on public.%I to authenticated',t); end if;
end loop;end $$;
drop policy if exists training_stores_read on public.ogawa_stores;
create policy training_stores_read on public.ogawa_stores for select to authenticated using(public.ogawa_training_store(id) or (public.ogawa_training_learner() and id=(select store_id from public.ogawa_learners where user_id=auth.uid())));
drop policy if exists training_staff_read on public.ogawa_training_staff;
create policy training_staff_read on public.ogawa_training_staff for select to authenticated using(user_id=auth.uid() or public.ogawa_training_owner());
drop policy if exists training_scopes_read on public.ogawa_training_scopes;
create policy training_scopes_read on public.ogawa_training_scopes for select to authenticated using(user_id=auth.uid() or public.ogawa_training_owner());
drop policy if exists training_learners_read on public.ogawa_learners;
create policy training_learners_read on public.ogawa_learners for select to authenticated using(public.ogawa_training_owner() or (active and public.ogawa_training_store(store_id)) or (user_id=auth.uid() and public.ogawa_training_learner()));
drop policy if exists training_items_read on public.ogawa_learning_items;
create policy training_items_read on public.ogawa_learning_items for select to authenticated using(public.ogawa_training_instructor() or (active and audience<>'employee' and public.ogawa_training_learner()));
drop policy if exists training_versions_read on public.ogawa_item_versions;
create policy training_versions_read on public.ogawa_item_versions for select to authenticated using(public.ogawa_training_instructor() or (audience<>'employee' and public.ogawa_training_learner() and exists(select 1 from public.ogawa_learning_items i where i.id=item_id and i.active and i.audience<>'employee')));
drop policy if exists training_progress_read on public.ogawa_learning_progress;
create policy training_progress_read on public.ogawa_learning_progress for select to authenticated using(public.ogawa_training_person(learner_id) or (learner_id=auth.uid() and public.ogawa_training_learner()));
drop policy if exists training_events_read on public.ogawa_learning_events;
create policy training_events_read on public.ogawa_learning_events for select to authenticated using(public.ogawa_training_person(learner_id) or (learner_id=auth.uid() and public.ogawa_training_learner()));
drop policy if exists training_notes_read on public.ogawa_store_notes;
create policy training_notes_read on public.ogawa_store_notes for select to authenticated using(public.ogawa_training_store(store_id) or (status='approved' and public.ogawa_training_learner() and store_id=(select store_id from public.ogawa_learners where user_id=auth.uid()) and exists(select 1 from public.ogawa_learning_items i where i.id=item_id and i.active and i.audience<>'employee')));

-- Preserve each original array position using a common stable ID.
insert into public.ogawa_learning_items(id,legacy_position,title,category)
values('legacy-01',0,'挨拶・接客','接客'),('legacy-02',1,'商品案内','接客'),('legacy-03',2,'レジ基本操作','レジ'),('legacy-04',3,'会計・決済','レジ'),('legacy-05',4,'返品対応','レジ'),('legacy-06',5,'品出し','商品管理'),('legacy-07',6,'在庫確認','商品管理'),('legacy-08',7,'賞味期限チェック','商品管理'),('legacy-09',8,'店内清掃','店舗運営'),('legacy-10',9,'開店準備','店舗運営'),('legacy-11',10,'閉店作業','店舗運営'),('legacy-12',11,'電話対応','接客') on conflict do nothing;
insert into public.ogawa_item_versions(item_id,revision,title,category,audience,kind,body,glass,ingredients,steps,cautions,photo_path,active) select id,revision,title,category,audience,kind,body,glass,ingredients,steps,cautions,photo_path,active from public.ogawa_learning_items on conflict do nothing;

create or replace function public.ogawa_issue_enrolment(s text) returns jsonb language plpgsql security definer set search_path='' as $$declare secret text; expiry timestamptz; begin
 if not public.ogawa_training_store(s) then raise exception '担当店舗のみ発行できます';end if;
 secret:=gen_random_uuid()::text||gen_random_uuid()::text;expiry:=now()+interval '24 hours';
 insert into public.ogawa_enrolment_links(token_hash,store_id,issuer,expires_at) values(encode(sha256(convert_to(secret,'UTF8')),'hex'),s,auth.uid(),expiry);
 return jsonb_build_object('token',secret,'store',s,'expires_at',expiry);end $$;
create or replace function public.ogawa_invite_info(secret text) returns jsonb language plpgsql security definer set search_path='' as $$declare answer jsonb;begin
 select jsonb_build_object('store',s.id,'name',s.name,'expires_at',e.expires_at) into answer from public.ogawa_enrolment_links e join public.ogawa_stores s on s.id=e.store_id where e.token_hash=encode(sha256(convert_to(secret,'UTF8')),'hex') and not e.revoked and e.expires_at>now();
 if answer is null then raise exception 'QRコードが期限切れ、または無効です。指導者に再発行してもらってください';end if;return answer;end $$;
create or replace function public.ogawa_register_learner() returns trigger language plpgsql security definer set search_path='' as $$declare target_store text;person_name text;begin
 if new.raw_user_meta_data->>'ogawa_app'='learner' then
 select store_id into target_store from public.ogawa_enrolment_links where token_hash=encode(sha256(convert_to(coalesce(new.raw_user_meta_data->>'enrolment_token',''),'UTF8')),'hex') and not revoked and expires_at>now() for share;
 person_name:=trim(coalesce(new.raw_user_meta_data->>'display_name',''));
 if target_store is null or person_name='' or length(person_name)>80 then raise exception '有効な店舗QRコードと氏名が必要です';end if;
 insert into public.ogawa_learners(user_id,name,store_id) values(new.id,person_name,target_store);
 update auth.users set raw_user_meta_data=raw_user_meta_data-'enrolment_token' where id=new.id;
 end if;return new;end $$;
drop trigger if exists ogawa_register_learner_after_signup on auth.users;
create trigger ogawa_register_learner_after_signup after insert on auth.users for each row execute function public.ogawa_register_learner();
revoke all on function public.ogawa_register_learner() from public,anon,authenticated;
-- Replace the old automatic editor grant. Metadata changes cannot elevate learners.
create or replace function public.ogawa_request_access() returns text language plpgsql security definer set search_path='' as $$begin
 if auth.uid() is null or exists(select 1 from public.ogawa_learners where user_id=auth.uid()) then raise exception 'アルバイト専用アプリからログインしてください';end if;
 if exists(select 1 from public.ogawa_members where user_id=auth.uid()) then return 'approved';end if;
 raise exception '管理者による社員権限の設定が必要です';end $$;

create or replace function public.ogawa_training_directory() returns jsonb language plpgsql security definer set search_path='' as $$begin
 if not public.ogawa_training_owner() then raise exception '管理者のみ操作できます';end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'email',u.email,'name',coalesce(u.raw_user_meta_data->>'display_name',u.email),'role',t.role,'stores',coalesce((select jsonb_agg(s.store_id) from public.ogawa_training_scopes s where s.user_id=u.id),'[]'::jsonb))) from auth.users u left join public.ogawa_training_staff t on t.user_id=u.id where not exists(select 1 from public.ogawa_learners l where l.user_id=u.id)),'[]'::jsonb);end $$;
create or replace function public.ogawa_set_instructor(person uuid,staff_role text,stores text[]) returns void language plpgsql security definer set search_path='' as $$begin
 if not public.ogawa_training_owner() then raise exception '管理者のみ操作できます';end if;
 if exists(select 1 from public.ogawa_learners where user_id=person) then raise exception 'アルバイトに社員権限は付与できません';end if;
 if staff_role not in('manager','trainer','none') or staff_role is null then raise exception '権限を選択してください';end if;
 if exists(select 1 from unnest(stores) s where not exists(select 1 from public.ogawa_stores where id=s)) then raise exception '店舗が不正です';end if;
 if staff_role='none' then delete from public.ogawa_training_staff where user_id=person;return;end if;
 insert into public.ogawa_training_staff values(person,staff_role) on conflict(user_id) do update set role=excluded.role;
 delete from public.ogawa_training_scopes where user_id=person;
 insert into public.ogawa_training_scopes select person,unnest(stores) on conflict do nothing;end $$;

create or replace function public.ogawa_learner_action(item text,expected_revision int,operation text) returns void language plpgsql security definer set search_path='' as $$declare course public.ogawa_learning_items%rowtype;p public.ogawa_learning_progress%rowtype;begin
 if not public.ogawa_training_learner() then raise exception '利用できません。メール確認または利用状態を確認してください';end if;
 select * into course from public.ogawa_learning_items where id=item and active and audience<>'employee' for share;
 if not found or course.revision<>expected_revision then raise exception '内容が更新されています。再読み込みしてください';end if;
 insert into public.ogawa_learning_progress(learner_id,item_id) values(auth.uid(),item) on conflict do nothing;
 select * into p from public.ogawa_learning_progress where learner_id=auth.uid() and item_id=item for update;
 if p.excluded then raise exception 'この項目は対象外です';end if;
 if operation in('study','submit') and course.kind<>'course' then raise exception 'レシピは習得判定の対象ではありません';end if;
 if operation='ack' then update public.ogawa_learning_progress set ack_revision=course.revision where learner_id=auth.uid() and item_id=item;
 elsif operation='study' then
 if p.status='pending' then raise exception '判定待ちです';end if;
 update public.ogawa_learning_progress set studied_revision=course.revision,ack_revision=course.revision,status=case when p.status='passed' and p.passed_revision>=course.retest_revision then 'passed' else 'studied' end where learner_id=auth.uid() and item_id=item;
 elsif operation='submit' then
 if p.status='pending' then raise exception '既に申請済みです';end if;
 if p.status='passed' and p.passed_revision>=course.retest_revision then raise exception '合格済みです';end if;
 if p.studied_revision<>course.revision then raise exception '先に学習済みにしてください';end if;
 update public.ogawa_learning_progress set status='pending',submitted_revision=course.revision where learner_id=auth.uid() and item_id=item;
 else raise exception '操作が不正です';end if;
 insert into public.ogawa_learning_events(learner_id,item_id,revision,action,actor) values(auth.uid(),item,course.revision,operation,auth.uid());end $$;
create or replace function public.ogawa_judge(person uuid,item text,submitted int,pass boolean,feedback text) returns void language plpgsql security definer set search_path='' as $$declare p public.ogawa_learning_progress%rowtype;course public.ogawa_learning_items%rowtype;begin
 if person=auth.uid() or not public.ogawa_training_person(person) then raise exception '担当店舗の本人以外だけを判定できます';end if;
 if not exists(select 1 from public.ogawa_learners where user_id=person and active) then raise exception '利用停止中です';end if;
 select * into course from public.ogawa_learning_items where id=item for share;
 select * into p from public.ogawa_learning_progress where learner_id=person and item_id=item for update;
 if not found or p.status<>'pending' or p.submitted_revision<>submitted or p.excluded then raise exception '申請が更新されています';end if;
 if submitted<course.retest_revision then raise exception '再学習の対象です。再申請が必要です';end if;
 if pass is null or (not pass and trim(coalesce(feedback,''))='') then raise exception '再練習には理由・改善点が必要です';end if;
 update public.ogawa_learning_progress set status=case when pass then 'passed' else 'retry' end,passed_revision=case when pass then submitted else passed_revision end where learner_id=person and item_id=item;
 insert into public.ogawa_learning_events(learner_id,item_id,revision,action,actor,comment) values(person,item,submitted,case when pass then 'passed' else 'retry' end,auth.uid(),coalesce(feedback,''));end $$;
create or replace function public.ogawa_exclude(person uuid,item text,is_excluded boolean) returns void language plpgsql security definer set search_path='' as $$begin
 if not public.ogawa_training_person(person) then raise exception '担当店舗のみ変更できます';end if;
 insert into public.ogawa_learning_progress(learner_id,item_id,excluded) values(person,item,is_excluded) on conflict(learner_id,item_id) do update set excluded=excluded.excluded;
 insert into public.ogawa_learning_events(learner_id,item_id,revision,action,actor,comment) select person,id,revision,'excluded',auth.uid(),case when is_excluded then '対象外に変更' else '対象に変更' end from public.ogawa_learning_items where id=item;end $$;
create or replace function public.ogawa_manage_learner(person uuid,new_store text,enabled boolean) returns void language plpgsql security definer set search_path='' as $$begin
 if not public.ogawa_training_owner() then raise exception '管理者のみ変更できます';end if;
 update public.ogawa_learners set store_id=new_store,active=enabled where user_id=person;
 if not found then raise exception '本人が見つかりません';end if;
 update auth.users set banned_until=case when enabled then null else '9999-12-31'::timestamptz end where id=person;end $$;

create or replace function public.ogawa_link_legacy(person uuid,legacy_id uuid,expected_updated timestamptz) returns void language plpgsql security definer set search_path='' as $$declare old_person public.ogawa_staff%rowtype;linked uuid;begin
 if not public.ogawa_training_owner() then raise exception '管理者のみ紐付けできます';end if;
 select * into old_person from public.ogawa_staff where id=legacy_id for update;
 if not found or old_person.type<>'アルバイト' or old_person.updated_at is distinct from expected_updated then raise exception '既存名簿が更新されています。再読み込みしてください';end if;
 select legacy_staff_id into linked from public.ogawa_learners where user_id=person for update;
 if not found or (linked is not null and linked<>legacy_id) then raise exception '本人の紐付けを確認してください';end if;
 update public.ogawa_learners set legacy_staff_id=legacy_id where user_id=person;
 with imported as (
 insert into public.ogawa_learning_progress(learner_id,item_id,studied_revision,ack_revision,status,passed_revision,excluded)
 select person,i.id,case when old_person.evaluations[i.legacy_position+1] in(2,3) then 1 else 0 end,1,case old_person.evaluations[i.legacy_position+1] when 3 then 'passed' when 2 then 'studied' else 'not_started' end,case when old_person.evaluations[i.legacy_position+1]=3 then 1 else 0 end,old_person.evaluations[i.legacy_position+1]=4
 from public.ogawa_learning_items i where i.legacy_position is not null and i.audience<>'employee'
 on conflict(learner_id,item_id) do nothing returning item_id
 ) insert into public.ogawa_learning_events(learner_id,item_id,revision,action,actor,comment)
 select person,i.id,1,'imported',auth.uid(),'管理者が既存名簿との紐付けを確認して評価を引き継ぎました（元の評価：'||old_person.evaluations[i.legacy_position+1]::text||'）'
 from imported r join public.ogawa_learning_items i on i.id=r.item_id;
end $$;
create or replace function public.ogawa_save_learning_item(payload jsonb,expected_revision int,change_mode text) returns text language plpgsql security definer set search_path='' as $$declare item text;v int;begin
 if not public.ogawa_training_owner() then raise exception '教育内容の変更は管理者のみ行えます';end if;
 if change_mode not in('normal','ack','retest') or change_mode is null or trim(coalesce(payload->>'title',''))='' then raise exception '内容が不正です';end if;
 item:=coalesce(nullif(payload->>'id',''),gen_random_uuid()::text);
 select revision into v from public.ogawa_learning_items where id=item for update;
 if found then
 if v<>expected_revision then raise exception '他の画面で更新済みです。再読み込みしてください';end if;v:=v+1;
 update public.ogawa_learning_items set title=payload->>'title',category=coalesce(payload->>'category','基本業務'),audience=payload->>'audience',kind=payload->>'kind',body=coalesce(payload->>'body',''),glass=coalesce(payload->>'glass',''),ingredients=coalesce(payload->>'ingredients',''),steps=coalesce(payload->>'steps',''),cautions=coalesce(payload->>'cautions',''),photo_path=coalesce(payload->>'photo_path',''),active=coalesce((payload->>'active')::boolean,true),revision=v,retest_revision=case when change_mode='retest' then v else retest_revision end,updated_at=now() where id=item;
 else
 if expected_revision<>0 then raise exception '項目が見つかりません';end if;v:=1;
 insert into public.ogawa_learning_items(id,title,category,audience,kind,body,glass,ingredients,steps,cautions,photo_path,active) values(item,payload->>'title',coalesce(payload->>'category','基本業務'),payload->>'audience',payload->>'kind',coalesce(payload->>'body',''),coalesce(payload->>'glass',''),coalesce(payload->>'ingredients',''),coalesce(payload->>'steps',''),coalesce(payload->>'cautions',''),coalesce(payload->>'photo_path',''),coalesce((payload->>'active')::boolean,true));end if;
 insert into public.ogawa_item_versions(item_id,revision,title,category,audience,kind,body,glass,ingredients,steps,cautions,photo_path,active) select id,revision,title,category,audience,kind,body,glass,ingredients,steps,cautions,photo_path,active from public.ogawa_learning_items where id=item;
 if change_mode='retest' then
 update public.ogawa_learning_progress set status='not_started' where item_id=item;
 insert into public.ogawa_learning_events(learner_id,item_id,revision,action,actor,comment) select user_id,item,v,'relearn',auth.uid(),'重要な更新のため再判定が必要です' from public.ogawa_learners where active and exists(select 1 from public.ogawa_learning_items where id=item and audience<>'employee');
 end if;return item;end $$;
create or replace function public.ogawa_submit_note(s text,item text,note text) returns void language plpgsql security definer set search_path='' as $$begin
 if not public.ogawa_training_store(s) or trim(note)='' then raise exception '担当店舗と本文を確認してください';end if;
 insert into public.ogawa_store_notes(store_id,item_id,body,author) values(s,item,note,auth.uid());end $$;
create or replace function public.ogawa_review_note(note_id uuid,approve boolean,feedback text) returns void language plpgsql security definer set search_path='' as $$declare n public.ogawa_store_notes%rowtype;begin
 if not public.ogawa_training_owner() then raise exception '承認は管理者のみ行えます';end if;
 select * into n from public.ogawa_store_notes where id=note_id for update;
 if not found or n.status<>'pending' then raise exception '申請が更新されています';end if;
 if approve is null or (not approve and trim(coalesce(feedback,''))='') then raise exception '差し戻し理由が必要です';end if;
 perform 1 from public.ogawa_learning_items where id=n.item_id for update;
 if approve then update public.ogawa_store_notes set status='superseded' where item_id=n.item_id and store_id=n.store_id and status='approved';end if;
 update public.ogawa_store_notes set status=case when approve then 'approved' else 'returned' end,reviewer=auth.uid(),reviewed_at=now(),reason=coalesce(feedback,'') where id=note_id;end $$;

-- Private photos: no public URLs, no unapproved note contents in images.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('ogawa-recipe-images','ogawa-recipe-images',false,5242880,array['image/png','image/jpeg','image/webp']) on conflict(id) do nothing;
drop policy if exists training_photos_read on storage.objects;
create policy training_photos_read on storage.objects for select to authenticated using(bucket_id='ogawa-recipe-images' and (public.ogawa_training_instructor() or (public.ogawa_training_learner() and exists(select 1 from public.ogawa_learning_items i where i.photo_path=name and i.active and i.audience<>'employee'))));
drop policy if exists training_photos_insert on storage.objects;
create policy training_photos_insert on storage.objects for insert to authenticated with check(bucket_id='ogawa-recipe-images' and public.ogawa_training_owner());

-- Do not expose the actor's login UUID to learners; display the recorded name.
revoke select on public.ogawa_learning_events from authenticated;
grant select(id,learner_id,item_id,revision,action,actor_name,comment,created_at) on public.ogawa_learning_events to authenticated;
revoke select on public.ogawa_store_notes from authenticated;
grant select(id,store_id,item_id,body,status,author_name,reviewer_name,reason,created_at,reviewed_at) on public.ogawa_store_notes to authenticated;
-- Expose only explicitly named operations. No direct client writes or privilege changes.
do $$ declare f record;begin
 for f in select p.oid::regprocedure signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('ogawa_training_owner','ogawa_training_instructor','ogawa_training_store','ogawa_training_learner','ogawa_training_person','ogawa_learner_route','ogawa_issue_enrolment','ogawa_invite_info','ogawa_training_directory','ogawa_link_legacy','ogawa_set_instructor','ogawa_learner_action','ogawa_judge','ogawa_exclude','ogawa_manage_learner','ogawa_save_learning_item','ogawa_submit_note','ogawa_review_note') loop
 execute format('revoke all on function %s from public, anon',f.signature);
 execute format('grant execute on function %s to authenticated',f.signature);
 end loop;end $$;
grant execute on function public.ogawa_invite_info(text) to anon;
-- 設定のみを追加します。このSQLを実行しても従業員は削除されません。
create or replace function public.ogawa_delete_part_time(
  target_staff uuid,
  confirmed_name text,
  expected_updated timestamptz,
  login_user uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  employee public.ogawa_staff%rowtype; linked_login uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from public.ogawa_admins where user_id = auth.uid()
  ) then
    raise exception 'アルバイトの完全削除は管理者のみ行えます';
  end if;
  select * into employee from public.ogawa_staff
    where id = target_staff for update;
  if not found then raise exception 'この従業員は既に削除されています'; end if;
  if employee.type <> 'アルバイト' then
    raise exception '社員データはこの機能では削除できません';
  end if;
  if confirmed_name is null or confirmed_name <> employee.name then
    raise exception '確認用の氏名が一致していません';
  end if;
  if expected_updated is null or employee.updated_at is distinct from expected_updated then
    raise exception '従業員情報が更新されています。再読み込みして確認してください';
  end if;
  select user_id into linked_login from public.ogawa_learners where legacy_staff_id=target_staff;
  if linked_login is not null and login_user is distinct from linked_login then
    raise exception 'この名簿には本人用アカウントが紐付いています。同じアカウントを選択してください';
  end if;
  if login_user is not null then
    -- 既存の管理者限定処理を利用。自分・管理者の削除もそこで拒否します。
    perform public.ogawa_delete_registered_user(login_user);
  end if;
  -- 進捗はこのレコードのevaluationsに保存されています。
  -- 外部参照が追加されていて削除できない場合は全処理をロールバックします。
  delete from public.ogawa_staff where id = target_staff;
  return jsonb_build_object('deleted_staff',target_staff,'deleted_login',login_user);
end;
$$;
revoke all on function public.ogawa_delete_part_time(uuid,text,timestamptz,uuid)
  from public, anon;
grant execute on function public.ogawa_delete_part_time(uuid,text,timestamptz,uuid)
  to authenticated;

commit;
