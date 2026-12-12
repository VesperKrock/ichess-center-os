begin;

create table ichess_private.business_code_counters (
  center_id text not null,
  code_type text not null check (code_type in ('HV', 'PT', 'PC')),
  last_number bigint not null check (last_number > 0),
  primary key (center_id, code_type)
);

revoke all on ichess_private.business_code_counters from public, anon, authenticated, service_role;

create function ichess_private.next_business_code(p_center_id text, p_code_type text)
returns text
language plpgsql
set search_path = ''
as $function$
declare
  v_number text;
begin
  insert into ichess_private.business_code_counters as counter (center_id, code_type, last_number)
  values (p_center_id, p_code_type, 1)
  on conflict (center_id, code_type) do update set last_number = counter.last_number + 1
  returning last_number::text into v_number;

  return pg_catalog.upper(p_center_id) || '-' || p_code_type || '-'
    || pg_catalog.lpad(v_number, greatest(4, pg_catalog.length(v_number)), '0');
end;
$function$;

create function ichess_private.assign_student_business_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_code text;
begin
  new.payload := new.payload - array['studentCode', 'code', 'internalCode'];
  if tg_op = 'UPDATE' then
    -- Keep identifiers already stored under any of the legacy keys.
    new.payload := new.payload || coalesce((
      select pg_catalog.jsonb_object_agg(item.key, item.value)
      from pg_catalog.jsonb_each(old.payload) as item
      where item.key in ('studentCode', 'code', 'internalCode')
    ), '{}'::jsonb);
    return new;
  end if;

  loop
    v_code := ichess_private.next_business_code(new.center_id, 'HV');
    exit when not exists (
      select 1 from public.center_cloud_entities e
      where e.center_id = new.center_id and e.entity_type = 'student'
        and v_code in (pg_catalog.upper(pg_catalog.btrim(e.payload->>'studentCode')),
                       pg_catalog.upper(pg_catalog.btrim(e.payload->>'code')),
                       pg_catalog.upper(pg_catalog.btrim(e.payload->>'internalCode')))
    );
  end loop;

  new.payload := pg_catalog.jsonb_set(new.payload, '{studentCode}', pg_catalog.to_jsonb(v_code));
  return new;
end;
$function$;

create trigger assign_student_business_code
before insert or update on public.center_cloud_entities
for each row when (new.entity_type = 'student')
execute function ichess_private.assign_student_business_code();

alter table public.finance_transaction add column document_code text;
create unique index finance_transaction_document_code_idx
  on public.finance_transaction(center_id, document_code) where document_code is not null;

create function ichess_private.assign_finance_document_code()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'UPDATE' then
    new.document_code := old.document_code;
  elsif new.source_module = 'hoc-phi' then
    -- Tuition receipts already carry their own immutable issued number.
    new.document_code := null;
  else
    new.document_code := ichess_private.next_business_code(new.center_id,
      case new.cashflow_type when 'EXPENSE' then 'PC' else 'PT' end);
  end if;
  return new;
end;
$function$;

create trigger assign_finance_document_code
before insert or update of document_code on public.finance_transaction
for each row execute function ichess_private.assign_finance_document_code();

revoke all on function ichess_private.next_business_code(text,text),
  ichess_private.assign_student_business_code(), ichess_private.assign_finance_document_code()
  from public, anon, authenticated, service_role;

create or replace function public.c5_4_list_finance_shared_truth(p_center_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
  v_transactions jsonb;
begin
  v_result := public.c5_4_list_finance_shared_truth_pre_f5b_receipt(p_center_id);
  if coalesce(v_result->>'ok', 'false') <> 'true'
     or pg_catalog.jsonb_typeof(v_result->'transactions') <> 'array' then
    return v_result;
  end if;
  select coalesce(pg_catalog.jsonb_agg(
    item.value || pg_catalog.jsonb_build_object(
      'tuition_allocation_minor', transaction.tuition_allocation_minor,
      'document_code', coalesce(receipt.receipt_number, transaction.document_code)
    ) order by item.position
  ), '[]'::jsonb)
  into v_transactions
  from pg_catalog.jsonb_array_elements(v_result->'transactions')
    with ordinality as item(value, position)
  join public.finance_transaction transaction
    on transaction.center_id = p_center_id
   and transaction.id = (item.value->>'id')::uuid
  left join public.center_tuition_receipts receipt
    on receipt.center_id = transaction.center_id and receipt.finance_transaction_id = transaction.id;
  return pg_catalog.jsonb_set(v_result, '{transactions}', v_transactions, true);
end;
$function$;

-- Retain the scoped locks and prefixes. Find previous transaction numbers by
-- their issued date even after the underlying transaction date is edited.
do $extend_existing_series$
declare
  v_patch record;
  v_definition text;
  v_old text;
  v_new text;
begin
  for v_patch in select * from (values
    ('public.c5_4_mutate_finance_shared_truth(text,jsonb,uuid)', 'v_sequence', 4, 't'),
    ('public.f5b_mutate_tuition_receipt_pre_final_business_alignment(text,jsonb,uuid)', 'v_transaction_sequence', 4, 'transaction'),
    ('public.f5b_mutate_tuition_receipt_pre_final_business_alignment(text,jsonb,uuid)', 'v_daily_sequence', 3, null)
  ) as patch(signature, variable_name, width, transaction_alias) loop
    v_definition := pg_catalog.pg_get_functiondef(v_patch.signature::regprocedure);
    v_old := pg_catalog.format('pg_catalog.lpad(%1$s::text, %2$s, ''0'')', v_patch.variable_name, v_patch.width);
    v_new := pg_catalog.format('pg_catalog.lpad(%1$s::text, greatest(%2$s, pg_catalog.length(%1$s::text)), ''0'')',
      v_patch.variable_name, v_patch.width);
    if pg_catalog.strpos(v_definition, v_old) = 0 then
      raise exception 'Business code sequence expression missing from %', v_patch.signature;
    end if;
    v_definition := pg_catalog.replace(v_definition, v_old, v_new);
    if v_patch.transaction_alias is null then
      -- An invalidated receipt can still carry a number that was already issued.
      v_old := 'where receipt.center_id = p_center_id and receipt.business_date = v_transaction_date'
        || E'\n      and receipt.invalidated_at is null;';
      v_new := 'where receipt.center_id = p_center_id and receipt.business_date = v_transaction_date;';
    else
      v_old := pg_catalog.format('and %s.transaction_date = v_transaction_date;', v_patch.transaction_alias);
      v_new := pg_catalog.format('and pg_catalog.split_part(%s.transaction_code, ''-'', 2) = pg_catalog.to_char(v_transaction_date, ''YYYYMMDD'');',
        v_patch.transaction_alias);
    end if;
    if pg_catalog.strpos(v_definition, v_old) = 0 then
      raise exception 'Business code scope expression missing from %', v_patch.signature;
    end if;
    execute pg_catalog.replace(v_definition, v_old, v_new);
  end loop;
end;
$extend_existing_series$;

notify pgrst, 'reload schema';
commit;
