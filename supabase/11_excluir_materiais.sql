-- Excluir materiais do estoque (tudo ou nada).
-- Tira o material das fichas técnicas e apaga o histórico de movimentos dele.
-- Materiais que aparecem em compras registradas não são excluídos.

create or replace function public.desfazer_movimento()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_nome text;
  v_unid text;
begin
  -- exclusão do próprio material: só apaga o histórico
  if current_setting('lp.excluindo_material', true) = '1' then
    return old;
  end if;
  if old.tipo not in ('consumo', 'perda') then
    raise exception 'Só dá para desfazer consumo ou perda.' using errcode = 'P0001';
  end if;
  update public.materiais set quantidade = quantidade + old.quantidade where id = old.material_id
  returning nome, unidade into v_nome, v_unid;
  if old.pedido_id is not null then
    insert into public.pedido_historico (pedido_id, texto)
    values (old.pedido_id, 'Material devolvido ao estoque: ' || trim(to_char(old.quantidade, 'FM999999990.##')) || ' ' || coalesce(v_unid, '') || ' de ' || coalesce(v_nome, 'material'));
  end if;
  return old;
end;
$$;

create or replace function public.excluir_materiais(p_ids uuid[])
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  if not interno.eh_membro() then
    raise exception 'Sem permissão.' using errcode = '42501';
  end if;
  if exists (select 1 from public.compra_itens where material_id = any(p_ids)) then
    raise exception 'Algum material aparece em compras registradas. Exclua a compra antes.' using errcode = 'P0001';
  end if;
  perform set_config('lp.excluindo_material', '1', true);
  delete from public.produto_insumos where material_id = any(p_ids);
  delete from public.materiais where id = any(p_ids);
  get diagnostics v_n = row_count;
  perform set_config('lp.excluindo_material', '0', true);
  return v_n;
end;
$$;

revoke execute on function public.excluir_materiais(uuid[]) from anon, public;
grant execute on function public.excluir_materiais(uuid[]) to authenticated;
