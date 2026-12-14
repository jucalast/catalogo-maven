-- Catálogo Maven Imports: login de clientes e dados salvos
-- Rode uma vez no Supabase: SQL Editor > New query > cole tudo > Run.

-- Perfil de cada cliente (criado sozinho no primeiro login)
create table if not exists public.perfis (
  id uuid primary key references auth.users on delete cascade,
  nome text,
  email text,
  foto text,
  criado_em timestamptz not null default now()
);

-- Orçamento em andamento (um por cliente)
create table if not exists public.carrinhos (
  user_id uuid primary key references auth.users on delete cascade,
  itens jsonb not null default '[]'::jsonb,
  atualizado_em timestamptz not null default now()
);

-- Produtos favoritos
create table if not exists public.favoritos (
  user_id uuid not null references auth.users on delete cascade,
  produto text not null,
  criado_em timestamptz not null default now(),
  primary key (user_id, produto)
);

-- Orçamentos que o cliente copiou para o WhatsApp
create table if not exists public.orcamentos (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  itens jsonb not null,
  total_pix numeric(12,2),
  total_10x numeric(12,2),
  pontos int,
  criado_em timestamptz not null default now()
);
create index if not exists orcamentos_user_idx on public.orcamentos (user_id, criado_em desc);

-- Pontos do Maven Club: só você lança (pelo painel do Supabase); o cliente só lê
create table if not exists public.pontos (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users on delete cascade,
  pontos int not null,              -- positivo = ganhou; negativo = usou
  motivo text,                      -- ex.: "Compra iPhone 17 Pro 14/12"
  criado_em timestamptz not null default now()
);
create index if not exists pontos_user_idx on public.pontos (user_id);

create or replace view public.saldo_pontos with (security_invoker = true) as
  select user_id, coalesce(sum(pontos), 0)::int as saldo
  from public.pontos group by user_id;

-- Segurança: cada cliente só enxerga e altera o que é dele
alter table public.perfis     enable row level security;
alter table public.carrinhos  enable row level security;
alter table public.favoritos  enable row level security;
alter table public.orcamentos enable row level security;
alter table public.pontos     enable row level security;

drop policy if exists "perfil: ler o seu" on public.perfis;
create policy "perfil: ler o seu" on public.perfis for select to authenticated using (id = auth.uid());
drop policy if exists "perfil: editar o seu" on public.perfis;
create policy "perfil: editar o seu" on public.perfis for update to authenticated using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "carrinho: tudo no seu" on public.carrinhos;
create policy "carrinho: tudo no seu" on public.carrinhos for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "favoritos: tudo nos seus" on public.favoritos;
create policy "favoritos: tudo nos seus" on public.favoritos for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "orcamentos: ler os seus" on public.orcamentos;
create policy "orcamentos: ler os seus" on public.orcamentos for select to authenticated using (user_id = auth.uid());
drop policy if exists "orcamentos: criar os seus" on public.orcamentos;
create policy "orcamentos: criar os seus" on public.orcamentos for insert to authenticated with check (user_id = auth.uid());

drop policy if exists "pontos: ler os seus" on public.pontos;
create policy "pontos: ler os seus" on public.pontos for select to authenticated using (user_id = auth.uid());
-- (sem política de escrita em pontos: o cliente não consegue se dar pontos)

-- Permissões da API (o projeto não libera tabelas novas sozinho; as regras acima limitam cada um ao que é seu)
grant usage on schema public to anon, authenticated;
grant select, update on public.perfis to authenticated;
grant select, insert, update, delete on public.carrinhos to authenticated;
grant select, insert, update, delete on public.favoritos to authenticated;
grant select, insert on public.orcamentos to authenticated;
grant select on public.pontos to authenticated;
grant select on public.saldo_pontos to authenticated;

-- Cria o perfil automaticamente no primeiro login com Google
create or replace function public.novo_cliente() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.perfis (id, nome, email, foto)
  values (new.id,
          coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name'),
          new.email,
          coalesce(new.raw_user_meta_data->>'avatar_url', new.raw_user_meta_data->>'picture'))
  on conflict (id) do nothing;
  return new;
end $$;
drop trigger if exists ao_criar_cliente on auth.users;
create trigger ao_criar_cliente after insert on auth.users
  for each row execute function public.novo_cliente();
