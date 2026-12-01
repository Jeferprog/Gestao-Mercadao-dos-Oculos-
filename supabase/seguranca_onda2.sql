-- ═══════════════════════════════════════════════════════════════════
--  SEGURANÇA — ONDA 2 · Bloquear contas criadas por pessoas de fora
--  Mercadão dos Óculos
--
--  O PROBLEMA
--  ----------
--  O sistema cria vendedores pelo cadastro público do Supabase. Por isso
--  uma pessoa de fora consegue criar uma conta sozinha (a chave pública
--  vai junto com o site), sem passar por Configurações → Vendedores.
--  Com as regras atuais, essa conta conseguiria:
--    • ver e BAIXAR os documentos anexados na Cobrança;
--    • enviar arquivos para o armazenamento do sistema;
--    • ler a Agenda e cadastrar ações/promoções falsas no Dashboard;
--    • ler as Configurações, as filiais e a lista de vendedores;
--    • escrever observações na Agenda e enviar Sugestões.
--
--  O QUE ESTE SCRIPT FAZ
--  ---------------------
--  • Cria a marcação "liberado" no cadastro de usuários.
--    TODOS os usuários que já existem ficam LIBERADOS → nada muda para
--    eles: as permissões continuam exatamente as mesmas de hoje.
--  • Conta criada por fora do sistema nasce NÃO liberada e não vê nada.
--  • Conta criada (ou editada) pelo administrador em Configurações →
--    Vendedores fica liberada.
--  • As regras que hoje valem para "qualquer usuário logado" passam a
--    valer para "qualquer usuário LIBERADO". Nenhuma outra regra muda.
--
--  É SEGURO?
--  ---------
--  • NÃO apaga nem altera dados de vendas, clientes, cobrança etc.
--  • Não muda o acesso de nenhum usuário já cadastrado.
--  • Pode ser executado mais de uma vez (idempotente).
--
--  Supabase → SQL Editor → New query → cole tudo → RUN.
--  Confira o resultado da última consulta (deve vir VAZIA).
-- ═══════════════════════════════════════════════════════════════════


-- ───────────────────────────────── 1. MARCAÇÃO "LIBERADO" ──
-- Quem já existe fica liberado (valor padrão).
alter table public.profiles
  add column if not exists liberado boolean not null default true;

-- Usuário liberado = tem cadastro e está liberado.
create or replace function public.usuario_liberado()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select coalesce((select liberado from public.profiles where id = auth.uid()), false)
$$;
grant execute on function public.usuario_liberado() to authenticated;

-- Conta nova nasce NÃO liberada (o administrador libera ao criar/editar).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  insert into public.profiles (id, nome, email, papel, liberado)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'nome', split_part(new.email, '@', 1)),
    new.email,
    'vendedor',
    false
  );
  return new;
end;
$$;


-- ───────────────────────────────── 2. DOCUMENTOS DA COBRANÇA ──
-- Mesmo acesso de hoje para os usuários liberados.

drop policy if exists "cobrancas_documentos_select" on public.cobrancas_documentos;
create policy "cobrancas_documentos_select" on public.cobrancas_documentos
  for select to authenticated using ( public.usuario_liberado() );

drop policy if exists "cobrancas_documentos_insert" on public.cobrancas_documentos;
create policy "cobrancas_documentos_insert" on public.cobrancas_documentos
  for insert to authenticated with check ( public.usuario_liberado() );

drop policy if exists "cobrancas_documentos_update" on public.cobrancas_documentos;
create policy "cobrancas_documentos_update" on public.cobrancas_documentos
  for update to authenticated
  using ( public.usuario_liberado() ) with check ( public.usuario_liberado() );

update storage.buckets set public = false where id = 'cobrancas-documentos';

drop policy if exists "cobrancas_docs_bucket_select" on storage.objects;
create policy "cobrancas_docs_bucket_select" on storage.objects
  for select to authenticated
  using ( bucket_id = 'cobrancas-documentos' and public.usuario_liberado() );

drop policy if exists "cobrancas_docs_bucket_insert" on storage.objects;
create policy "cobrancas_docs_bucket_insert" on storage.objects
  for insert to authenticated
  with check ( bucket_id = 'cobrancas-documentos' and public.usuario_liberado() );


-- ───────────────────────────────── 3. AGENDA, SUGESTÕES, CONFIGURAÇÕES, FILIAIS ──

drop policy if exists "agenda_ler" on public.agenda;
create policy "agenda_ler" on public.agenda
  for select to authenticated using ( public.usuario_liberado() );

drop policy if exists "agenda_inserir" on public.agenda;
create policy "agenda_inserir" on public.agenda
  for insert to authenticated
  with check ( autor_id = auth.uid() and public.usuario_liberado() );

drop policy if exists "agenda_obs_ler" on public.agenda_observacoes;
create policy "agenda_obs_ler" on public.agenda_observacoes
  for select to authenticated using ( public.usuario_liberado() );

drop policy if exists "agenda_obs_inserir" on public.agenda_observacoes;
create policy "agenda_obs_inserir" on public.agenda_observacoes
  for insert to authenticated with check ( public.usuario_liberado() );

drop policy if exists "agenda_obs_alterar" on public.agenda_observacoes;
create policy "agenda_obs_alterar" on public.agenda_observacoes
  for update to authenticated
  using ( public.usuario_liberado() ) with check ( public.usuario_liberado() );

drop policy if exists "sugestoes_inserir" on public.sugestoes;
create policy "sugestoes_inserir" on public.sugestoes
  for insert to authenticated
  with check ( autor_id = auth.uid() and public.usuario_liberado() );

drop policy if exists "configuracoes_select" on public.configuracoes;
create policy "configuracoes_select" on public.configuracoes
  for select to authenticated using ( public.usuario_liberado() );

drop policy if exists "filiais_select" on public.filiais;
create policy "filiais_select" on public.filiais
  for select to authenticated using ( public.usuario_liberado() );

-- Lista de nomes dos vendedores: só para usuários liberados.
create or replace view public.vendedores_lista as
  select id, nome, ativo
    from public.profiles
   where public.usuario_liberado();
grant select on public.vendedores_lista to authenticated;


-- ───────────────────────────────── 4. CONFERÊNCIA DE "BOLETO EMITIDO" ──
-- Mesma função de antes; só não roda para conta não liberada.
create or replace function public.atualizar_boletos_emitidos_vendas()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer;
begin
  if not public.usuario_liberado() then
    return 0;
  end if;

  with v as (
    select v.id, v.data_venda::date as dv, v.pagamento_modalidade as m, v.parcelas,
           public.nome_comparavel(coalesce(nullif(trim(v.pagador), ''), v.nome_cliente)) as nome_pag
      from public.vendas v
     where v.pagamento_modalidade in ('boleto','boleto_multicredito','boleto_multicredito_sem','crediario_entrada','crediario')
       and v.parcelas is not null
       and coalesce(v.efetivada, true)
  ),
  p as (
    select v.*, (x->>'valor')::numeric as pv
      from v, jsonb_array_elements(v.parcelas) x
     where not ((x->>'n')::int = 1 and v.m in ('boleto','boleto_multicredito','crediario_entrada'))
  ),
  achados as (
    select p.id, min(coalesce(b.data_emissao, b.created_at::date)) as emitido
      from p
      join public.cobrancas_devedores d on public.nome_comparavel(d.nome_pagador) = p.nome_pag
      join public.cobrancas_boletos b on b.devedor_id = d.id
       and abs(b.valor - p.pv) <= 0.10
       and b.data_vencimento between p.dv and p.dv + 400
     group by p.id
  ),
  alvo as (
    select v.id, a.emitido from v left join achados a on a.id = v.id
  )
  update public.vendas t
     set boleto_emitido_em = alvo.emitido
    from alvo
   where t.id = alvo.id
     and t.boleto_emitido_em is distinct from alvo.emitido;
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.atualizar_boletos_emitidos_vendas() to authenticated;


-- ═══════════════════════════════════════════════════════════════════
--  CONFERÊNCIA — regras que ainda liberam acesso a QUALQUER conta logada
--  (inclusive de pessoas de fora). O resultado deve vir VAZIO.
--  Se aparecer alguma linha, me mande o print.
-- ═══════════════════════════════════════════════════════════════════
select schemaname as esquema, tablename as tabela, policyname as regra, cmd as operacao
  from pg_policies
 where schemaname in ('public', 'storage')
   and (coalesce(qual, '') = 'true' or coalesce(with_check, '') = 'true'
        or (qual is null and with_check is null))
 order by 1, 2, 3;
