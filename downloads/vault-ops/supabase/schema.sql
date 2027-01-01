-- ============================================================================
-- VaultOps — schema do Supabase (plano free) para sincronizar o cofre
-- ============================================================================
-- COMO USAR: cole este arquivo inteiro no SQL Editor do seu projeto Supabase
-- e clique em "Run". Pode rodar de novo sem medo: ele é idempotente
-- (não apaga dados, só cria o que falta e reaplica as políticas).
-- Passo a passo completo: veja GUIA-NUVEM.md nesta mesma pasta.
--
-- DECISÃO DE ARQUITETURA — itens CIFRADOS NO CLIENTE (escolhida)
-- ----------------------------------------------------------------------------
-- Cada item do cofre sobe para o Supabase JÁ CIFRADO no navegador do Carlos
-- (AES-GCM 256, chave derivada da senha do cofre via PBKDF2-SHA256 — o mesmo
-- esquema de partes/04-cripto.js). O servidor guarda só texto cifrado:
-- título, descrição, código, tags e passo a passo ficam DENTRO do payload
-- cifrado e nunca aparecem em claro no banco.
--
-- Por que não guardar em claro protegido só por RLS?
--   RLS é uma ótima trava de acesso, mas se um dia houver um vazamento do
--   banco, um backup exposto ou um acesso indevido ao painel, itens em claro
--   estariam legíveis. Com payload cifrado, quem pegar o banco leva só
--   texto cifrado inútil sem a senha do cofre — a mesma garantia do cofre
--   local. A senha do cofre nunca é enviada ao Supabase (a senha da conta
--   Supabase Auth é outra coisa e também nunca aparece aqui).
--
-- Custos honestos dessa escolha:
--   * O servidor não consegue buscar por título/tag/código: a busca acontece
--     no navegador, depois de decifrar (para um cofre pessoal, é instantâneo).
--   * Esqueceu a senha do cofre = nem a nuvem salva. Backup continua essencial.
--   * Metadados mínimos ficam visíveis no banco: quantos itens existem,
--     tamanho aproximado de cada um e datas de criação/edição. Conteúdo, não.
--
-- Para um aparelho novo derivar a MESMA chave a partir da senha, os
-- parâmetros do cofre (salt, iterações e o marcador cifrado de verificação)
-- ficam na tabela cofre_config — são os mesmos dados não-secretos que já
-- ficam no IndexedDB local e no arquivo de backup.
-- ============================================================================

-- gen_random_uuid() já vem no Postgres moderno do Supabase; a extensão é
-- apenas uma garantia para projetos antigos.
create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
-- Função utilitária: mantém updated_at sempre atual em qualquer UPDATE.
-- ----------------------------------------------------------------------------
create or replace function public.definir_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ----------------------------------------------------------------------------
-- cofre_config: parâmetros de criptografia do cofre de cada usuário.
-- Uma linha por usuário. Nada aqui é segredo (salt e marcador cifrado são
-- públicos por design), mas mesmo assim só o dono enxerga a própria linha.
-- ----------------------------------------------------------------------------
create table if not exists public.cofre_config (
  user_id            uuid primary key
                       references auth.users (id) on delete cascade,
  versao             integer not null default 1
                       check (versao >= 1),
  kdf_algoritmo      text not null default 'PBKDF2'
                       check (kdf_algoritmo = 'PBKDF2'),
  kdf_hash           text not null default 'SHA-256'
                       check (kdf_hash = 'SHA-256'),
  -- Nunca aceitar parâmetros fracos vindos de um cliente adulterado.
  kdf_iteracoes      integer not null
                       check (kdf_iteracoes >= 210000),
  kdf_salt           text not null,  -- base64, 32 bytes aleatórios
  marcador_iv        text not null,  -- base64, IV do marcador
  marcador_ciphertext text not null, -- base64, "VAULTOPS_OK_V1" cifrado
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

comment on table public.cofre_config is
  'VaultOps: parâmetros PBKDF2 + marcador cifrado por usuário (sem segredos; a senha nunca sai do aparelho).';

-- ----------------------------------------------------------------------------
-- cofre_itens: um item do cofre por linha, payload sempre cifrado.
-- O cliente gera o id (uuid) para poder criar itens offline e sincronizar
-- depois sem conflito de chave. Exclusão é "suave" (excluido_em) para a
-- lixeira e para propagar a exclusão aos outros aparelhos na sincronização;
-- a linha pode ser apagada de verdade depois (DELETE continua permitido).
-- ----------------------------------------------------------------------------
create table if not exists public.cofre_itens (
  id                 uuid primary key default gen_random_uuid(),
  user_id            uuid not null default auth.uid()
                       references auth.users (id) on delete cascade,
  payload_iv         text not null,  -- base64, IV novo a cada salvamento
  payload_ciphertext text not null,  -- base64, JSON do item cifrado (AES-GCM)
  versao             integer not null default 1
                       check (versao >= 1), -- sobe a cada edição (controle de conflito)
  excluido_em        timestamptz,    -- null = ativo; preenchido = lixeira
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

comment on table public.cofre_itens is
  'VaultOps: itens do cofre cifrados no cliente (AES-GCM). O servidor nunca vê o conteúdo em claro.';
comment on column public.cofre_itens.versao is
  'Versão do item, incrementada pelo cliente a cada edição; ajuda a detectar edição simultânea em dois aparelhos.';
comment on column public.cofre_itens.excluido_em is
  'Exclusão suave (lixeira/sincronização). NULL = item ativo.';

-- Índices: a consulta típica é "meus itens, do mais recente para o mais antigo"
-- e a sincronização incremental é "meus itens alterados desde X".
create index if not exists cofre_itens_user_updated_idx
  on public.cofre_itens (user_id, updated_at desc);

create index if not exists cofre_itens_user_ativos_idx
  on public.cofre_itens (user_id, updated_at desc)
  where excluido_em is null;

-- ----------------------------------------------------------------------------
-- Triggers de updated_at automático
-- ----------------------------------------------------------------------------
drop trigger if exists cofre_config_updated_at on public.cofre_config;
create trigger cofre_config_updated_at
  before update on public.cofre_config
  for each row execute function public.definir_updated_at();

drop trigger if exists cofre_itens_updated_at on public.cofre_itens;
create trigger cofre_itens_updated_at
  before update on public.cofre_itens
  for each row execute function public.definir_updated_at();

-- ----------------------------------------------------------------------------
-- Row Level Security: cada usuário só enxerga e mexe nas PRÓPRIAS linhas.
-- Sem login (papel anon), nada é acessível. A anon key do site é pública por
-- design; quem protege os dados é esta RLS + o payload cifrado.
-- ----------------------------------------------------------------------------
alter table public.cofre_config enable row level security;
alter table public.cofre_itens  enable row level security;

-- Permissões de tabela: só usuários logados (authenticated). A RLS abaixo
-- ainda filtra linha a linha dentro desse papel.
revoke all on table public.cofre_config from public, anon;
revoke all on table public.cofre_itens  from public, anon;
grant select, insert, update, delete on table public.cofre_config to authenticated;
grant select, insert, update, delete on table public.cofre_itens  to authenticated;

-- Políticas de cofre_config (dono = auth.uid())
drop policy if exists "cofre_config: dono le"        on public.cofre_config;
drop policy if exists "cofre_config: dono cria"      on public.cofre_config;
drop policy if exists "cofre_config: dono atualiza"  on public.cofre_config;
drop policy if exists "cofre_config: dono apaga"     on public.cofre_config;

create policy "cofre_config: dono le"
  on public.cofre_config for select
  to authenticated
  using (auth.uid() = user_id);

create policy "cofre_config: dono cria"
  on public.cofre_config for insert
  to authenticated
  with check (auth.uid() = user_id);

create policy "cofre_config: dono atualiza"
  on public.cofre_config for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy "cofre_config: dono apaga"
  on public.cofre_config for delete
  to authenticated
  using (auth.uid() = user_id);

-- Políticas de cofre_itens (dono = auth.uid())
drop policy if exists "cofre_itens: dono le"        on public.cofre_itens;
drop policy if exists "cofre_itens: dono cria"      on public.cofre_itens;
drop policy if exists "cofre_itens: dono atualiza"  on public.cofre_itens;
drop policy if exists "cofre_itens: dono apaga"     on public.cofre_itens;

create policy "cofre_itens: dono le"
  on public.cofre_itens for select
  to authenticated
  using (auth.uid() = user_id);

create policy "cofre_itens: dono cria"
  on public.cofre_itens for insert
  to authenticated
  with check (auth.uid() = user_id);

create policy "cofre_itens: dono atualiza"
  on public.cofre_itens for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

create policy "cofre_itens: dono apaga"
  on public.cofre_itens for delete
  to authenticated
  using (auth.uid() = user_id);

-- ============================================================================
-- Fim. Conferência rápida (opcional, no SQL Editor):
--   select tablename, rowsecurity from pg_tables
--   where schemaname = 'public' and tablename like 'cofre_%';
-- As duas tabelas devem aparecer com rowsecurity = true.
-- ============================================================================
