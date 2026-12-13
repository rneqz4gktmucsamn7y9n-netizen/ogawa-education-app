begin;
-- 機能の設定のみ。実行しても社員やアカウントは削除されません。
create or replace function public.ogawa_delete_employee(
 target_staff uuid, confirmed_name text, expected_updated timestamptz, login_user uuid default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare employee public.ogawa_staff%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.ogawa_admins where user_id=auth.uid()) then
  raise exception '社員の完全削除は管理者のみ行えます';
 end if;
 select * into employee from public.ogawa_staff where id=target_staff for update;
 if not found then raise exception 'この従業員は既に削除されています';end if;
 if employee.type is distinct from '新入社員' then raise exception '社員の名簿から選択してください';end if;
 if confirmed_name is null or confirmed_name<>employee.name then raise exception '確認用の氏名が一致していません';end if;
 if expected_updated is null or employee.updated_at is distinct from expected_updated then
  raise exception '従業員情報が更新されています。再読み込みして確認してください';
 end if;
 if login_user is not null then
  -- 社員名簿の削除操作からアルバイト本人用アカウントを削除しない。
  if exists(select 1 from public.ogawa_learners where user_id=login_user) then
   raise exception 'アルバイト本人用アカウントは社員の削除では選択できません';
  end if;
  -- 自分・管理者のアカウント削除は既存の管理者限定処理でも拒否。
  perform public.ogawa_delete_registered_user(login_user);
 end if;
 delete from public.ogawa_staff where id=target_staff;
 return jsonb_build_object('deleted_staff',target_staff,'deleted_login',login_user);
end;
$$;
revoke all on function public.ogawa_delete_employee(uuid,text,timestamptz,uuid) from public,anon;
grant execute on function public.ogawa_delete_employee(uuid,text,timestamptz,uuid) to authenticated;
notify pgrst, 'reload schema';
commit;
