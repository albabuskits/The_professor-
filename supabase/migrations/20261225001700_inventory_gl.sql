-- The Professor — 0017: value stock adjustments and count differences in the ledger
--
-- Stock transfers only move value between warehouses and therefore need no ledger
-- entry. Adjustments and inventory count differences change the total value of
-- inventory, so they post a balanced entry against the general expense account
-- (shortage = expense, overage = reduction of expense).

create or replace function app.post_inventory_value_entry(
  p_tenant_id uuid,
  p_entry_date date,
  p_reference_type text,
  p_reference_id uuid,
  p_idempotency_key text,
  p_reference text,
  p_description text,
  p_quantity numeric,
  p_unit_cost numeric,
  p_performed_by uuid
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_value numeric(19, 4);
  v_inventory uuid;
  v_expense uuid;
  v_lines jsonb;
begin
  v_value := round(abs(p_quantity) * coalesce(p_unit_cost, 0), 4);
  if v_value <= 0 then
    return null;
  end if;

  v_inventory := app.system_account_id(p_tenant_id, 'inventory');
  v_expense := app.system_account_id(p_tenant_id, 'expense_general');

  if p_quantity > 0 then
    v_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_inventory, 'debit', v_value, 'credit', 0, 'description', p_description),
      jsonb_build_object('account_id', v_expense, 'debit', 0, 'credit', v_value, 'description', p_description)
    );
  else
    v_lines := jsonb_build_array(
      jsonb_build_object('account_id', v_expense, 'debit', v_value, 'credit', 0, 'description', p_description),
      jsonb_build_object('account_id', v_inventory, 'debit', 0, 'credit', v_value, 'description', p_description)
    );
  end if;

  return app.post_journal_entry_internal(
    p_tenant_id, p_entry_date, p_description, v_lines, p_reference_type, p_reference_id,
    p_idempotency_key, p_reference, null, p_performed_by
  );
end;
$$;

create or replace function public.adjust_stock(
  p_tenant_id uuid,
  p_warehouse_id uuid,
  p_product_id uuid,
  p_quantity numeric,
  p_reason text,
  p_idempotency_key text default null,
  p_movement_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_existing public.inventory_movements;
  v_cost numeric(19, 4) := 0;
  v_product public.products;
begin
  perform app.require_permission(p_tenant_id, 'inventory.adjust');
  if p_quantity is null or p_quantity = 0 then
    raise exception 'adjustment quantity must not be zero' using errcode = '22023';
  end if;
  if p_quantity <> round(p_quantity, 4) then
    raise exception 'adjustment quantity may have at most 4 decimal places' using errcode = '22023';
  end if;
  if p_reason is null or length(btrim(p_reason)) = 0 then
    raise exception 'an adjustment reason is required' using errcode = '22023';
  end if;

  if p_idempotency_key is not null then
    select * into v_existing from public.inventory_movements
    where tenant_id = p_tenant_id and idempotency_key = p_idempotency_key;
    if found then
      if v_existing.product_id <> p_product_id or v_existing.warehouse_id <> p_warehouse_id
         or v_existing.quantity <> p_quantity then
        raise exception 'idempotency key % was already used for a different movement', p_idempotency_key
          using errcode = '23505';
      end if;
      return v_existing.id;
    end if;
  end if;

  select * into v_product from public.products
    where id = p_product_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'product not found in this business' using errcode = 'P0002';
  end if;
  v_cost := coalesce(v_product.average_cost, v_product.purchase_price, 0);

  v_id := coalesce(p_movement_id, gen_random_uuid());
  insert into public.inventory_movements (
    id, tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
    movement_date, reference_type, notes, idempotency_key, created_by
  ) values (
    v_id, p_tenant_id, p_warehouse_id, p_product_id, 'adjustment', p_quantity, v_cost,
    current_date, 'adjustment', btrim(p_reason), p_idempotency_key, auth.uid()
  );

  if v_product.track_inventory then
    perform app.post_inventory_value_entry(
      p_tenant_id, current_date, 'inventory_adjustment', v_id,
      'inventory_adjustment:' || v_id::text || ':value',
      null,
      'Stock adjustment ' || coalesce(nullif(v_product.name_ar, ''), v_product.name) || ': ' || btrim(p_reason),
      p_quantity, v_cost, auth.uid()
    );
  end if;

  perform app.record_tenant_audit(
    p_tenant_id, 'inventory.adjusted', 'inventory_movement', v_id::text, null,
    jsonb_build_object('product_id', p_product_id, 'warehouse_id', p_warehouse_id, 'quantity', p_quantity),
    jsonb_build_object('reason', p_reason)
  );
  return v_id;
end;
$$;

create or replace function public.complete_inventory_count(p_count_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count public.inventory_counts;
  v_item record;
  v_stock numeric(19, 4);
  v_diff numeric(19, 4);
  v_cost numeric(19, 4);
  v_product public.products;
  v_movement_id uuid;
begin
  select * into v_count from public.inventory_counts where id = p_count_id for update;
  if not found then
    raise exception 'inventory count not found' using errcode = 'P0002';
  end if;
  perform app.require_permission(v_count.tenant_id, 'inventory.adjust');
  if v_count.status = 'completed' then
    return p_count_id;
  end if;
  if v_count.status <> 'draft' then
    raise exception 'only draft inventory counts can be completed' using errcode = '55000';
  end if;

  for v_item in
    select i.* from public.inventory_count_items i
    where i.count_id = p_count_id order by i.product_id
  loop
    select coalesce(sum(m.quantity), 0) into v_stock
    from public.inventory_movements m
    where m.tenant_id = v_count.tenant_id
      and m.warehouse_id = v_count.warehouse_id
      and m.product_id = v_item.product_id;

    select * into v_product from public.products
      where id = v_item.product_id and tenant_id = v_count.tenant_id for update;
    v_cost := coalesce(v_product.average_cost, v_product.purchase_price, 0);

    v_diff := v_item.counted_quantity - v_stock;
    if v_diff <> 0 then
      v_movement_id := gen_random_uuid();
      insert into public.inventory_movements (
        id, tenant_id, warehouse_id, product_id, movement_type, quantity, unit_cost,
        movement_date, reference_type, reference_id, notes, idempotency_key, created_by
      ) values (
        v_movement_id, v_count.tenant_id, v_count.warehouse_id, v_item.product_id, 'count', v_diff, v_cost,
        v_count.count_date, 'inventory_count', p_count_id, 'Inventory count ' || v_count.count_no,
        'count:' || p_count_id::text || ':' || v_item.product_id::text, auth.uid()
      );

      if v_product.track_inventory then
        perform app.post_inventory_value_entry(
          v_count.tenant_id, v_count.count_date, 'inventory_count', p_count_id,
          'inventory_count:' || p_count_id::text || ':' || v_item.product_id::text || ':value',
          v_count.count_no,
          'Inventory count ' || v_count.count_no || ' ' || coalesce(nullif(v_product.name_ar, ''), v_product.name),
          v_diff, v_cost, auth.uid()
        );
      end if;
    end if;
  end loop;

  update public.inventory_counts set status = 'completed', completed_at = now() where id = p_count_id;
  perform app.record_tenant_audit(
    v_count.tenant_id, 'inventory.count.completed', 'inventory_count', p_count_id::text,
    jsonb_build_object('status', 'draft'), jsonb_build_object('status', 'completed')
  );
  return p_count_id;
end;
$$;
