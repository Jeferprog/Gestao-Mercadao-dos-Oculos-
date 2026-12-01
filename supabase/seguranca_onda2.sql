-- ═══════════════════════════════════════════════════════════════════
--  SEGURANÇA — ONDA 2
--  Mercadão dos Óculos
--
--  O PROBLEMA
--  ----------
--  O sistema cria vendedores pelo cadastro público do Supabase. Por isso
--  qualquer pessoa na internet consegue criar uma conta sozinha (a chave
--  pública vai junto com o site). Essa conta nasce como "vendedor sem
--  filial" e, com as regras atuais, ela conseguiria:
--    • ver e BAIXAR todos os documentos anexados na Cobrança;
--    • enviar arquivos para o armazenamento do sistema;
--    • ler a Agenda e cadastrar ações/promoções falsas no Dashboard;
--    • ler as Configurações, as filiais e a lista de vendedores;
--    • escrever observações na Agenda e enviar Sugestões.
--  Além disso, vendedores de uma filial viam os documentos de devedores
--  de TODAS as filiais.
--
--  O QUE ESTE SCRIPT FAZ
--  ---------------------
--  • Cria a regra "usuário interno": administrador, ou vendedor ATIVO
--    com filial. Contas criadas por estranhos não têm filial → não veem
--    nada.
--  • Vendedor DESATIVADO em Configurações → Vendedores perde o acesso
--    aos dados (antes ele continuava entrando e vendo tudo da filial).
--  • Documentos da Cobrança: cada vendedor vê/anexa só os dos devedores
--    da PRÓPRIA filial; o administrador vê todos.
--  • Contas novas nascem INATIVAS. Quem cria pelo sistema (Configurações
--    → Vendedores) já ativa na hora.
--  • Reforça a remoção de regras antigas "liberado para todos".
--
--  É SEGURO?
--  ---------
--  • NÃO apaga nem altera nenhum dado de vendas, clientes, cobrança etc.
--    Só troca regras de acesso.
--  • Pode ser executado mais de uma vez (idempotente).
--
--  ANTES DE RODAR, GARANTA QUE:
--  • Todo vendedor que usa o sistema tem FILIAL e está ATIVO
--    (Configurações → Vendedores).
--
--  Supabase → SQL Editor → New query → cole tudo → RUN.
--  Confira o resultado da última consulta (deve vir VAZIA).
-- ═══════════════════════════════════════════════════════════════════


-- ───────────────────────────────── 1. FUNÇÕES DE ACESSO ──

-- Filial do usuário logado — só se ele estiver ATIVO.
create or replace function public.current_filial_id()
returns uuid
language sql
security definer
stable
set search_path = public
as $$
  select filial_id
    from public.profiles
   where id = auth.uid()
     and coalesce(ativo, true)
$$;

-- Usuário interno = administrador, ou vendedor ativo com filial.
create or replace function public.usuario_interno()
returns boolean
language sql
security definer
stable
set search_path = public
as $$
  select public.is_admin() or public.current_filial_id() is not null
$$;
grant execute on function public.usuario_interno() to authenticated;

-- Conta nova nasce INATIVA e como vendedor (o admin ativa ao criar).
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  insert into public.profiles (id, nome, email, papel, ativo)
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


-- ───────────────────────────────── 2. REGRAS ANTIGAS "LIBERADO PARA TODOS" ──
-- Já deveriam ter sido removidas pela Onda 1; removidas de novo por garantia.
drop policy if exists "profiles_select"                   on public.profiles;
drop policy if exists "vendas_authenticated"              on public.vendas;
drop policy if exists "cobrancas_devedores_authenticated" on public.cobrancas_devedores;
drop policy if exists "cobrancas_boletos_authenticated"   on public.cobrancas_boletos;


-- ───────────────────────────────── 3. DOCUMENTOS DA COBRANÇA ──

drop policy if exists "cobrancas_documentos_select" on public.cobrancas_documentos;
create policy "cobrancas_documentos_select" on public.cobrancas_documentos
  for select to authenticated
  using ( public.is_admin() or exists (
    select 1 from public.cobrancas_devedores d
     where d.id = cobrancas_documentos.devedor_id
       and d.filial_id = public.current_filial_id() ) );

drop policy if exists "cobrancas_documentos_insert" on public.cobrancas_documentos;
create policy "cobrancas_documentos_insert" on public.cobrancas_documentos
  for insert to authenticated
  with check ( public.is_admin() or exists (
    select 1 from public.cobrancas_devedores d
     where d.id = cobrancas_documentos.devedor_id
       and d.filial_id = public.current_filial_id() ) );

drop policy if exists "cobrancas_documentos_update" on public.cobrancas_documentos;
create policy "cobrancas_documentos_update" on public.cobrancas_documentos
  for update to authenticated
  using ( public.is_admin() or exists (
    select 1 from public.cobrancas_devedores d
     where d.id = cobrancas_documentos.devedor_id
       and d.filial_id = public.current_filial_id() ) )
  with check ( public.is_admin() or exists (
    select 1 from public.cobrancas_devedores d
     where d.id = cobrancas_documentos.devedor_id
       and d.filial_id = public.current_filial_id() ) );

-- Arquivos (os caminhos são "<id do devedor>/<arquivo>").
update storage.buckets set public = false where id = 'cobrancas-documentos';

drop policy if exists "cobrancas_docs_bucket_select" on storage.objects;
create policy "cobrancas_docs_bucket_select" on storage.objects
  for select to authenticated
  using ( bucket_id = 'cobrancas-documentos' and ( public.is_admin() or exists (
    select 1 from public.cobrancas_devedores d
     where d.id::text = (storage.foldername(objects.name))[1]
       and d.filial_id = public.current_filial_id() ) ) );

drop policy if exists "cobrancas_docs_bucket_insert" on storage.objects;
create policy "cobrancas_docs_bucket_insert" on storage.objects
  for insert to authenticated
  with check ( bucket_id = 'cobrancas-documentos' and ( public.is_admin() or exists (
    select 1 from public.cobrancas_devedores d
     where d.id::text = (storage.foldername(objects.name))[1]
       and d.filial_id = public.current_filial_id() ) ) );

-- Administrador: tudo (inclui substituir arquivo na restauração de backup).
drop policy if exists "cobrancas_docs_bucket_admin" on storage.objects;
create policy "cobrancas_docs_bucket_admin" on storage.objects
  for all to authenticated
  using ( bucket_id = 'cobrancas-documentos' and public.is_admin() )
  with check ( bucket_id = 'cobrancas-documentos' and public.is_admin() );


-- ───────────────────────────────── 4. AGENDA, SUGESTÕES, CONFIGURAÇÕES, FILIAIS ──

drop policy if exists "agenda_ler" on public.agenda;
create policy "agenda_ler" on public.agenda
  for select to authenticated using ( public.usuario_interno() );

drop policy if exists "agenda_inserir" on public.agenda;
create policy "agenda_inserir" on public.agenda
  for insert to authenticated
  with check ( autor_id = auth.uid() and public.usuario_interno() );

drop policy if exists "agenda_obs_ler" on public.agenda_observacoes;
create policy "agenda_obs_ler" on public.agenda_observacoes
  for select to authenticated using ( public.usuario_interno() );

drop policy if exists "agenda_obs_inserir" on public.agenda_observacoes;
create policy "agenda_obs_inserir" on public.agenda_observacoes
  for insert to authenticated with check ( public.usuario_interno() );

drop policy if exists "agenda_obs_alterar" on public.agenda_observacoes;
create policy "agenda_obs_alterar" on public.agenda_observacoes
  for update to authenticated
  using ( public.usuario_interno() ) with check ( public.usuario_interno() );

drop policy if exists "sugestoes_inserir" on public.sugestoes;
create policy "sugestoes_inserir" on public.sugestoes
  for insert to authenticated
  with check ( autor_id = auth.uid() and public.usuario_interno() );

drop policy if exists "configuracoes_select" on public.configuracoes;
create policy "configuracoes_select" on public.configuracoes
  for select to authenticated using ( public.usuario_interno() );

drop policy if exists "filiais_select" on public.filiais;
create policy "filiais_select" on public.filiais
  for select to authenticated using ( public.usuario_interno() );

-- Lista de nomes dos vendedores (usada nas telas): só para usuários internos.
create or replace view public.vendedores_lista as
  select id, nome, ativo
    from public.profiles
   where public.usuario_interno();
grant select on public.vendedores_lista to authenticated;


-- ───────────────────────────────── 5. CONFERÊNCIA DE "BOLETO EMITIDO" ──
-- Mesma função de antes; agora só roda para usuário interno.
create or replace function public.atualizar_boletos_emitidos_vendas()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer;
begin
  if not public.usuario_interno() then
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
--  CONFERÊNCIA — regras que ainda liberam acesso a QUALQUER usuário logado.
--  O resultado deve vir VAZIO. Se aparecer alguma linha, me mande o print.
-- ═══════════════════════════════════════════════════════════════════
select schemaname as esquema, tablename as tabela, policyname as regra, cmd as operacao
  from pg_policies
 where schemaname in ('public', 'storage')
   and (coalesce(qual, '') = 'true' or coalesce(with_check, '') = 'true'
        or (qual is null and with_check is null))
 order by 1, 2, 3;
