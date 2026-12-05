-- Orçamento profissional: dados completos do cliente, dados da empresa e condições de pagamento.

-- 1) Cadastro de clientes mais completo (pessoa física ou jurídica)
alter table public.clientes
  add column if not exists tipo_pessoa text not null default 'PF' check (tipo_pessoa in ('PF','PJ')),
  add column if not exists documento text,
  add column if not exists email text,
  add column if not exists cep text,
  add column if not exists rua text,
  add column if not exists numero text,
  add column if not exists complemento text,
  add column if not exists bairro text,
  add column if not exists cidade text,
  add column if not exists uf text;

-- 2) Orçamento guarda uma "foto" dos dados do cliente no momento da emissão
alter table public.orcamentos
  add column if not exists cliente_id uuid references public.clientes(id) on delete set null,
  add column if not exists cliente_dados jsonb not null default '{}'::jsonb,
  add column if not exists condicoes_pagamento text;

-- 3) Dados da LP Personalizados (aparecem em todos os orçamentos)
alter table public.configuracoes
  add column if not exists empresa jsonb not null default
    '{"nome_fantasia":"LP Personalizados","telefone":"(19) 99650-7490","validade_dias":7}'::jsonb;

-- 4) Salvar orçamento com os dados novos (e atualizar o cadastro do cliente, se pedido)
create or replace function public.salvar_orcamento(p jsonb)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_id uuid := nullif(p->>'id', '')::uuid;
  v_num integer;
  v_item jsonb;
  v_ordem integer := 0;
  v_cd jsonb := coalesce(p->'cliente_dados', '{}'::jsonb);
  v_cli uuid := nullif(p->>'cliente_id', '')::uuid;
  v_nome text := trim(coalesce(p->>'cliente_nome', ''));
begin
  if not interno.eh_membro() then
    raise exception 'Seu usuário não tem acesso ao sistema.' using errcode = 'P0001';
  end if;
  if v_nome = '' then
    raise exception 'Informe o nome do cliente.' using errcode = 'P0001';
  end if;
  if jsonb_array_length(coalesce(p->'itens', '[]'::jsonb)) = 0 then
    raise exception 'O orçamento precisa de pelo menos um item.' using errcode = 'P0001';
  end if;

  -- cadastro do cliente
  if coalesce((p->>'salvar_cliente')::boolean, false) then
    if v_cli is not null and exists (select 1 from public.clientes where id = v_cli) then
      update public.clientes set
        nome = v_nome,
        telefone = coalesce(nullif(trim(coalesce(p->>'contato', '')), ''), telefone),
        tipo_pessoa = case when v_cd->>'tipo' in ('PF','PJ') then v_cd->>'tipo' else tipo_pessoa end,
        documento = nullif(trim(coalesce(v_cd->>'documento', '')), ''),
        email = nullif(trim(coalesce(v_cd->>'email', '')), ''),
        cep = nullif(trim(coalesce(v_cd->>'cep', '')), ''),
        rua = nullif(trim(coalesce(v_cd->>'rua', '')), ''),
        numero = nullif(trim(coalesce(v_cd->>'numero', '')), ''),
        complemento = nullif(trim(coalesce(v_cd->>'complemento', '')), ''),
        bairro = nullif(trim(coalesce(v_cd->>'bairro', '')), ''),
        cidade = nullif(trim(coalesce(v_cd->>'cidade', '')), ''),
        uf = nullif(upper(trim(coalesce(v_cd->>'uf', ''))), '')
      where id = v_cli;
    else
      insert into public.clientes (nome, telefone, tipo_pessoa, documento, email, cep, rua, numero, complemento, bairro, cidade, uf)
      values (v_nome, nullif(trim(coalesce(p->>'contato', '')), ''),
              case when v_cd->>'tipo' = 'PJ' then 'PJ' else 'PF' end,
              nullif(trim(coalesce(v_cd->>'documento', '')), ''), nullif(trim(coalesce(v_cd->>'email', '')), ''),
              nullif(trim(coalesce(v_cd->>'cep', '')), ''), nullif(trim(coalesce(v_cd->>'rua', '')), ''),
              nullif(trim(coalesce(v_cd->>'numero', '')), ''), nullif(trim(coalesce(v_cd->>'complemento', '')), ''),
              nullif(trim(coalesce(v_cd->>'bairro', '')), ''), nullif(trim(coalesce(v_cd->>'cidade', '')), ''),
              nullif(upper(trim(coalesce(v_cd->>'uf', ''))), ''))
      returning id into v_cli;
    end if;
  end if;

  if v_id is null then
    insert into public.orcamentos (cliente_nome, contato, data, validade, prazo, canal, status, desconto, frete, observacoes,
                                   cliente_id, cliente_dados, condicoes_pagamento)
    values (v_nome, nullif(trim(coalesce(p->>'contato', '')), ''),
            coalesce(nullif(p->>'data', '')::date, current_date), nullif(p->>'validade', '')::date,
            nullif(trim(coalesce(p->>'prazo', '')), ''), coalesce(nullif(p->>'canal', ''), 'WhatsApp'),
            coalesce(nullif(p->>'status', ''), 'elaboracao'),
            coalesce(nullif(p->>'desconto', '')::numeric, 0), coalesce(nullif(p->>'frete', '')::numeric, 0),
            nullif(trim(coalesce(p->>'observacoes', '')), ''),
            v_cli, v_cd, nullif(trim(coalesce(p->>'condicoes_pagamento', '')), ''))
    returning id, numero into v_id, v_num;
  else
    update public.orcamentos set
      cliente_nome = v_nome, contato = nullif(trim(coalesce(p->>'contato', '')), ''),
      data = coalesce(nullif(p->>'data', '')::date, data), validade = nullif(p->>'validade', '')::date,
      prazo = nullif(trim(coalesce(p->>'prazo', '')), ''), canal = coalesce(nullif(p->>'canal', ''), canal),
      status = coalesce(nullif(p->>'status', ''), status),
      desconto = coalesce(nullif(p->>'desconto', '')::numeric, 0), frete = coalesce(nullif(p->>'frete', '')::numeric, 0),
      observacoes = nullif(trim(coalesce(p->>'observacoes', '')), ''),
      cliente_id = coalesce(v_cli, cliente_id), cliente_dados = v_cd,
      condicoes_pagamento = nullif(trim(coalesce(p->>'condicoes_pagamento', '')), ''),
      atualizado_em = now()
    where id = v_id returning numero into v_num;
    if v_num is null then raise exception 'Orçamento não encontrado.' using errcode = 'P0001'; end if;
    delete from public.orcamento_itens where orcamento_id = v_id;
  end if;

  for v_item in select * from jsonb_array_elements(p->'itens') loop
    v_ordem := v_ordem + 1;
    insert into public.orcamento_itens (orcamento_id, ordem, produto_id, descricao, variacao, quantidade,
                                        custo_unitario, acrescimo_percentual, preco_unitario, insumos)
    values (v_id, v_ordem, nullif(v_item->>'produto_id', '')::uuid, trim(v_item->>'descricao'),
            nullif(trim(coalesce(v_item->>'variacao', '')), ''), (v_item->>'quantidade')::numeric,
            coalesce(nullif(v_item->>'custo_unitario', '')::numeric, 0), nullif(v_item->>'acrescimo_percentual', '')::numeric,
            coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0), coalesce(v_item->'insumos', '[]'::jsonb));
  end loop;
  return v_num;
end;
$$;

revoke execute on function public.salvar_orcamento(jsonb) from anon, public;
grant execute on function public.salvar_orcamento(jsonb) to authenticated;
