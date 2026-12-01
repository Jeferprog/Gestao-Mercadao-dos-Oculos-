-- ═══════════════════════════════════════════════════════════════════
--  SEGURANÇA — ONDA 2b · Regras extras encontradas na conferência
--  Mercadão dos Óculos
--
--  A conferência da Onda 2 mostrou 4 regras que não estão nos arquivos
--  do projeto (criadas direto no painel do Supabase) e que liberavam
--  acesso a QUALQUER conta logada — inclusive de pessoas de fora:
--    • cobrancas_boletos     · authenticated_full_access (tudo)
--    • cobrancas_devedores   · authenticated_full_access (tudo)
--    • cobrancas_documentos  · doc_read          (leitura)
--    • cobrancas_importacoes · importacoes_read  (leitura)
--
--  Este script mantém as 4 regras com o MESMO efeito para os usuários
--  cadastrados (liberados) e só deixa de fora as contas de fora.
--  Não apaga nem altera dados. Pode ser executado mais de uma vez.
--
--  Supabase → SQL Editor → New query → cole tudo → RUN.
--  A última consulta deve vir VAZIA.
-- ═══════════════════════════════════════════════════════════════════

alter policy "authenticated_full_access" on public.cobrancas_boletos
  using ( public.usuario_liberado() ) with check ( public.usuario_liberado() );

alter policy "authenticated_full_access" on public.cobrancas_devedores
  using ( public.usuario_liberado() ) with check ( public.usuario_liberado() );

alter policy "doc_read" on public.cobrancas_documentos
  using ( public.usuario_liberado() );

alter policy "importacoes_read" on public.cobrancas_importacoes
  using ( public.usuario_liberado() );


-- CONFERÊNCIA — regras que ainda liberam acesso a qualquer conta logada.
select schemaname as esquema, tablename as tabela, policyname as regra, cmd as operacao
  from pg_policies
 where schemaname in ('public', 'storage')
   and (coalesce(qual, '') = 'true' or coalesce(with_check, '') = 'true'
        or (qual is null and with_check is null))
 order by 1, 2, 3;
