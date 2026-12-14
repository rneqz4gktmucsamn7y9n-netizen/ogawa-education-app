begin;
-- 設定のみ。実行するだけでは誰も合格になりません。drink-training.sql導入後に実行。
create table if not exists public.ogawa_drink_direct_passes(
 id uuid primary key, learner_id uuid not null references public.ogawa_learners(user_id) on delete cascade,
 item_id text not null references public.ogawa_learning_items(id), revision integer not null, cycle integer not null,
 reason text not null check(length(trim(reason))>0), actor uuid references auth.users(id) on delete set null,
 actor_name text not null default '', created_at timestamptz not null default now());
alter table public.ogawa_drink_direct_passes enable row level security;
revoke all on public.ogawa_drink_direct_passes from public,anon,authenticated;
grant select(id,learner_id,item_id,revision,cycle,reason,actor_name,created_at) on public.ogawa_drink_direct_passes to authenticated;
drop policy if exists drink_direct_pass_read on public.ogawa_drink_direct_passes;
create policy drink_direct_pass_read on public.ogawa_drink_direct_passes for select to authenticated using(public.ogawa_training_person(learner_id) or (learner_id=auth.uid() and public.ogawa_training_learner()));
drop trigger if exists drink_direct_pass_actor on public.ogawa_drink_direct_passes;
create trigger drink_direct_pass_actor before insert on public.ogawa_drink_direct_passes for each row execute function public.ogawa_event_actor_name();
create or replace function public.ogawa_drink_pass_guard() returns trigger language plpgsql security definer set search_path='' as $$declare i public.ogawa_learning_items%rowtype;t boolean;n integer;all_ok boolean;s public.ogawa_drink_settings%rowtype;begin
 if new.status<>'passed' then return new;end if;
 if tg_op='UPDATE' then if old.status='passed' and old.passed_revision=new.passed_revision then return new;end if;end if;
 select * into i from public.ogawa_learning_items where id=new.item_id;
 if not i.drink_practical then return new;end if;
 if not i.active or i.audience='employee' then raise exception 'このドリンクは現在の判定対象ではありません';end if;
 select success into t from public.ogawa_drink_observations where learner_id=new.learner_id and item_id=new.item_id and cycle=new.drink_cycle and revision>=i.retest_revision and phase='test' order by id desc limit 1;
 select count(*),bool_and(success) into n,all_ok from(select success from public.ogawa_drink_observations where learner_id=new.learner_id and item_id=new.item_id and cycle=new.drink_cycle and revision>=i.retest_revision and phase='service' order by id desc limit 3) x;
 if (t is distinct from true or n<>3 or all_ok is distinct from true) and not exists(select 1 from public.ogawa_drink_direct_passes d where d.learner_id=new.learner_id and d.item_id=new.item_id and d.cycle=new.drink_cycle and d.revision=new.passed_revision and d.actor=auth.uid()) then raise exception '合格には助言なしの実技テストと、営業中の作成から提供まで3回連続の成功記録が必要です';end if;
 if i.heating_size is not null then
 select d.* into s from public.ogawa_drink_settings d join public.ogawa_learners l on l.store_id=d.store_id where l.user_id=new.learner_id;
 if s.watt is null or (i.heating_size='small' and s.small_seconds is null) or (i.heating_size='large' and s.large_seconds is null) then raise exception '日本酒の加熱出力・秒数を実物確認し、店舗設定の承認を完了してください';end if;
 end if;return new;end $$;

create or replace function public.ogawa_direct_pass_drink(person uuid,item text,expected_revision integer,reason text,operation_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare i public.ogawa_learning_items%rowtype; p public.ogawa_learning_progress%rowtype; prior public.ogawa_drink_direct_passes%rowtype;
begin
 if person=auth.uid() or not public.ogawa_training_person(person) or not exists(select 1 from public.ogawa_learners where user_id=person and active) then raise exception '担当店舗の本人以外だけを判定できます';end if;
 if operation_id is null or length(trim(coalesce(reason,'')))=0 then raise exception '一発合格の確認内容・理由を記入してください';end if;
 select * into prior from public.ogawa_drink_direct_passes where id=operation_id;
 if found then
  if prior.actor is distinct from auth.uid() or prior.learner_id<>person or prior.item_id<>item or prior.revision<>expected_revision or prior.reason<>trim(reason) then raise exception '別の記録に使用済みの操作です';end if;
  return;
 end if;
 select * into i from public.ogawa_learning_items where id=item and kind='course' and drink_practical and active and audience<>'employee' for share;
 if not found or i.revision is distinct from expected_revision then raise exception '内容が更新されています。再読み込みしてください';end if;
 insert into public.ogawa_learning_progress(learner_id,item_id) values(person,item) on conflict do nothing;
 select * into p from public.ogawa_learning_progress where learner_id=person and item_id=item for update;
 if p.excluded then raise exception '対象外の項目は合格にできません';end if;
 if p.status='passed' and p.passed_revision>=i.retest_revision then raise exception '合格済みです。再確認の予定から記録してください';end if;
 insert into public.ogawa_drink_direct_passes(id,learner_id,item_id,revision,cycle,reason,actor) values(operation_id,person,item,i.revision,p.drink_cycle,trim(reason),auth.uid());
 update public.ogawa_learning_progress set status='passed',passed_revision=i.revision where learner_id=person and item_id=item;
 insert into public.ogawa_learning_events(learner_id,item_id,revision,action,actor,comment) values(person,item,i.revision,'drink_direct_passed',auth.uid(),'一発合格：'||trim(reason));
end $$;
revoke all on function public.ogawa_direct_pass_drink(uuid,text,integer,text,uuid) from public,anon;
grant execute on function public.ogawa_direct_pass_drink(uuid,text,integer,text,uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
