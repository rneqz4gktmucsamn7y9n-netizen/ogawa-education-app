begin;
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
  employee public.ogawa_staff%rowtype;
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
