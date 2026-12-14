-- Pode Comer? RJ — script do banco (Supabase)
-- Preparado em 12/12/2026 para a retomada de segunda-feira, 14/12/2026.
-- Rodar no SQL Editor do projeto Supabase, DEPOIS de o Fabio confirmar.
-- Pode rodar mais de uma vez: tabelas e pratos nao duplicam.

create extension if not exists unaccent;

-- Quem pode moderar (Fabio entra aqui depois do primeiro login com Google)
create table if not exists public.moderadores (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text,
  criado_em timestamptz not null default now()
);

create or replace function public.eh_moderador()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.moderadores m where m.user_id = auth.uid());
$$;

-- Pratos que valem para todo mundo (base inicial + aprovados na moderacao)
create table if not exists public.pratos (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  nome_normalizado text not null,
  palavras_chave text[] not null default '{}',
  kcal integer not null check (kcal >= 0),
  saude numeric(3,1) not null check (saude >= 0 and saude <= 10),
  proteina numeric(2,1) not null check (proteina >= 0 and proteina <= 3),
  tags text[] not null default '{}',
  troca text,
  zoacao text,
  estado text not null default 'RJ',
  origem text not null default 'base' check (origem in ('base','comunidade')),
  ativo boolean not null default true,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);
create unique index if not exists pratos_nome_normalizado_uidx
  on public.pratos (nome_normalizado);

-- Sugestoes da comunidade: filtro automatico + aprovacao do Fabio
create table if not exists public.sugestoes (
  id uuid primary key default gen_random_uuid(),
  nome text not null,
  nome_normalizado text not null,
  descricao text,
  kcal integer check (kcal is null or kcal >= 0),
  saude numeric(3,1) check (saude is null or (saude >= 0 and saude <= 10)),
  proteina numeric(2,1) check (proteina is null or (proteina >= 0 and proteina <= 3)),
  tags text[] not null default '{}',
  filtro_automatico jsonb,
  status text not null default 'pendente'
    check (status in ('pendente','aprovada','rejeitada')),
  sugerido_por uuid references auth.users(id) on delete set null,
  revisado_por uuid references auth.users(id) on delete set null,
  revisado_em timestamptz,
  motivo_rejeicao text,
  criado_em timestamptz not null default now()
);
create index if not exists sugestoes_status_idx on public.sugestoes (status, criado_em);
create index if not exists sugestoes_nome_normalizado_idx on public.sugestoes (nome_normalizado);

-- Aprendizado global: o que as pessoas perguntam (principalmente o que nao foi encontrado)
create table if not exists public.consultas (
  id uuid primary key default gen_random_uuid(),
  termo text not null,
  termo_normalizado text not null,
  encontrou boolean not null default false,
  objetivo text,
  veredito text,
  criado_em timestamptz not null default now()
);
create index if not exists consultas_termo_idx on public.consultas (termo_normalizado, criado_em);

-- Normalizacao automatica (minusculas, sem acento) para barrar duplicados
create or replace function public.normalizar_nome()
returns trigger language plpgsql as $$
begin
  if tg_table_name = 'consultas' then
    new.termo_normalizado := trim(regexp_replace(lower(unaccent(new.termo)), '\s+', ' ', 'g'));
  else
    new.nome_normalizado := trim(regexp_replace(lower(unaccent(new.nome)), '\s+', ' ', 'g'));
  end if;
  return new;
end $$;

drop trigger if exists pratos_normalizar on public.pratos;
create trigger pratos_normalizar before insert or update of nome on public.pratos
  for each row execute function public.normalizar_nome();
drop trigger if exists sugestoes_normalizar on public.sugestoes;
create trigger sugestoes_normalizar before insert or update of nome on public.sugestoes
  for each row execute function public.normalizar_nome();
drop trigger if exists consultas_normalizar on public.consultas;
create trigger consultas_normalizar before insert or update of termo on public.consultas
  for each row execute function public.normalizar_nome();

-- Seguranca (RLS): leitura publica dos pratos ativos; escrita so de moderador.
-- Sugestao: usuario logado cria e ve as suas; moderador ve e revisa todas.
alter table public.moderadores enable row level security;
alter table public.pratos enable row level security;
alter table public.sugestoes enable row level security;
alter table public.consultas enable row level security;

drop policy if exists pratos_leitura_publica on public.pratos;
create policy pratos_leitura_publica on public.pratos
  for select using (ativo or public.eh_moderador());
drop policy if exists pratos_escrita_moderador on public.pratos;
create policy pratos_escrita_moderador on public.pratos
  for all using (public.eh_moderador()) with check (public.eh_moderador());

drop policy if exists sugestoes_criar_logado on public.sugestoes;
create policy sugestoes_criar_logado on public.sugestoes
  for insert to authenticated with check (sugerido_por = auth.uid());
drop policy if exists sugestoes_ler on public.sugestoes;
create policy sugestoes_ler on public.sugestoes
  for select using (sugerido_por = auth.uid() or public.eh_moderador());
drop policy if exists sugestoes_revisar_moderador on public.sugestoes;
create policy sugestoes_revisar_moderador on public.sugestoes
  for update using (public.eh_moderador()) with check (public.eh_moderador());
drop policy if exists sugestoes_apagar_moderador on public.sugestoes;
create policy sugestoes_apagar_moderador on public.sugestoes
  for delete using (public.eh_moderador());

drop policy if exists consultas_registrar on public.consultas;
create policy consultas_registrar on public.consultas
  for insert to anon, authenticated with check (true);
drop policy if exists consultas_ler_moderador on public.consultas;
create policy consultas_ler_moderador on public.consultas
  for select using (public.eh_moderador());

drop policy if exists moderadores_ler_proprio on public.moderadores;
create policy moderadores_ler_proprio on public.moderadores
  for select using (user_id = auth.uid() or public.eh_moderador());

grant select on public.pratos to anon, authenticated;
grant insert, update, delete on public.pratos to authenticated;
grant select, insert, update, delete on public.sugestoes to authenticated;
grant insert on public.consultas to anon, authenticated;
grant select on public.consultas to authenticated;
grant select on public.moderadores to authenticated;

-- Carga inicial: pratos que ja existem no app (nao duplica se rodar de novo)
insert into public.pratos
  (nome, nome_normalizado, palavras_chave, kcal, saude, proteina, tags, troca, zoacao, estado, origem)
values
  ('Salada completa', 'salada completa', array['salada']::text[], 180, 9.5, 1, '{}'::text[], 'Mantém assim e capricha numa proteína por cima.', 'Folha, cor e dignidade. Quem é você e o que fez com o réu?', 'RJ', 'base'),
  ('Frango grelhado', 'frango grelhado', array['frango grelhado','peito de frango','frango']::text[], 280, 9, 3, array['carne']::text[], 'Isso aqui já é a troca esperta dos outros.', 'Proteína limpa, sem fritura, sem drama. O tribunal aprova.', 'RJ', 'base'),
  ('Peixe grelhado', 'peixe grelhado', array['peixe grelhado','salmão','tilápia','peixe']::text[], 300, 9, 3, array['peixe']::text[], 'Um limãozinho por cima e vira restaurante chique.', 'Ômega 3 e consciência tranquila. Raro por aqui.', 'RJ', 'base'),
  ('Ovo cozido', 'ovo cozido', array['ovo cozido','ovos cozidos']::text[], 78, 9, 2, array['ovo']::text[], 'Dois ovos e um café: café da manhã de gente séria.', 'Barato, proteico e sem frescura. Nota de conduta exemplar.', 'RJ', 'base'),
  ('Omelete', 'omelete', array['omelete']::text[], 220, 8, 2.5, array['ovo']::text[], 'Joga legumes dentro e vira refeição completa.', 'Ovo mexido com autoestima. Aprovado.', 'RJ', 'base'),
  ('Arroz com feijão', 'arroz com feijao', array['arroz com feijão','arroz e feijão']::text[], 450, 8.5, 2, '{}'::text[], 'Metade do prato de salada e você zerou o jogo.', 'O clássico brasileiro que nutricionista nenhum tem coragem de condenar.', 'RJ', 'base'),
  ('Feijoada completa', 'feijoada completa', array['feijoada']::text[], 900, 4, 2.5, array['carne','sodio']::text[], 'Feijão preto simples com couve e laranja: 90% do prazer, metade do estrago.', 'Isso não é almoço, é um evento com consequências.', 'RJ', 'base'),
  ('Tapioca', 'tapioca', array['tapioca']::text[], 240, 7, 0.5, '{}'::text[], 'Recheia com frango ou queijo branco pra segurar a fome.', 'Leve e sem glúten — mas sozinha é só um abraço de carboidrato.', 'RJ', 'base'),
  ('Cuscuz nordestino', 'cuscuz nordestino', array['cuscuz']::text[], 260, 7.5, 1, '{}'::text[], 'Com ovo mexido do lado, vira café da manhã campeão.', 'Respeito máximo. Só não afoga na manteiga.', 'RJ', 'base'),
  ('Aveia com banana', 'aveia com banana', array['aveia']::text[], 290, 9, 1.5, '{}'::text[], 'Já é o lanche que os outros fingem que comem.', 'Fibra, saciedade e zero vergonha.', 'RJ', 'base'),
  ('Iogurte natural / grego', 'iogurte natural / grego', array['iogurte grego','iogurte natural','iogurte']::text[], 140, 8.5, 2, array['lactose']::text[], 'Com morango picado, nem precisa de açúcar.', 'Proteína disfarçada de sobremesa. Esperto.', 'RJ', 'base'),
  ('Whey protein', 'whey protein', array['whey','shake de proteína']::text[], 120, 8, 3, array['lactose']::text[], 'Bate com banana e gelo que fica milkshake do bem.', 'O queridinho da academia, absolvido.', 'RJ', 'base'),
  ('Banana', 'banana', array['banana']::text[], 105, 8.5, 0.5, '{}'::text[], 'Pré-treino de pobre e de campeão olímpico.', 'Potássio, energia e zero culpa.', 'RJ', 'base'),
  ('Maçã', 'maca', array['maçã']::text[], 95, 9, 0, '{}'::text[], 'Com uma colher de pasta de amendoim, segura a tarde toda.', 'Uma por dia mantém o juiz longe. Dizem.', 'RJ', 'base'),
  ('Laranja', 'laranja', array['laranja']::text[], 62, 9, 0.5, '{}'::text[], 'Come a fruta em vez do suco: a fibra agradece.', 'Vitamina C com bagaço e dignidade.', 'RJ', 'base'),
  ('Morango', 'morango', array['morango','morangos']::text[], 50, 9.5, 0.5, '{}'::text[], 'Com iogurte grego vira sobremesa de verdade.', 'Doce, leve e fotogênico. Injusto com as outras frutas.', 'RJ', 'base'),
  ('Abacate', 'abacate', array['abacate']::text[], 240, 9, 1, '{}'::text[], 'Meio abacate com limão e sal: gordura boa sem exagero.', 'Gordura boa, sim. Mas é calórico, não é ar.', 'RJ', 'base'),
  ('Castanhas e nozes', 'castanhas e nozes', array['castanha','nozes','amêndoa','mix de castanhas']::text[], 180, 8.5, 1, '{}'::text[], 'Um punhado pequeno. Não o pacote inteiro, réu.', 'Saudável e traiçoeiro: 10 castanhas já são um lanche inteiro.', 'RJ', 'base'),
  ('Batata-doce', 'batata-doce', array['batata-doce','batata doce']::text[], 180, 9, 1, '{}'::text[], 'Com frango grelhado é o prato oficial de quem treina.', 'Carboidrato com diploma. Aprovada.', 'RJ', 'base'),
  ('Sopa de legumes', 'sopa de legumes', array['sopa de legumes','sopa']::text[], 200, 9, 1, '{}'::text[], 'Bate um frango desfiado dentro pra virar refeição.', 'Quentinha, leve e sem ficha criminal.', 'RJ', 'base'),
  ('Atum', 'atum', array['atum']::text[], 180, 8.5, 3, array['peixe','sodio']::text[], 'No azeite ou na água, tanto faz: proteína barata e séria.', 'A lata mais respeitada da despensa.', 'RJ', 'base'),
  ('Carne moída magra (patinho)', 'carne moida magra (patinho)', array['patinho','carne moída']::text[], 320, 7.5, 3, array['carne']::text[], 'Refoga com legumes e rende a semana toda.', 'Proteína de verdade, sem o show de gordura da picanha.', 'RJ', 'base'),
  ('Tofu', 'tofu', array['tofu']::text[], 140, 9, 2.5, '{}'::text[], 'Temperado e grelhado, até carnívoro respeita.', 'Proteína vegetal sem fazer barulho.', 'RJ', 'base'),
  ('Lentilha / grão-de-bico', 'lentilha / grao-de-bico', array['lentilha','grão-de-bico','grao de bico']::text[], 260, 9, 2, '{}'::text[], 'Na salada ou na sopa, segura a fome por horas.', 'Fibra e proteína de planta. O tribunal se curva.', 'RJ', 'base'),
  ('Pipoca caseira', 'pipoca caseira', array['pipoca']::text[], 150, 7.5, 1, '{}'::text[], 'Sem manteiga e com pouco sal: lanche de cinema absolvido.', 'Grão integral disfarçado de diversão. Só não afoga no óleo.', 'RJ', 'base'),
  ('Milho cozido', 'milho cozido', array['milho cozido','milho']::text[], 130, 8, 1, '{}'::text[], 'Um fio de azeite em vez de manteiga e tá perfeito.', 'Simples, doce e honesto.', 'RJ', 'base'),
  ('Queijo minas / branco', 'queijo minas / branco', array['queijo minas','queijo branco','ricota']::text[], 120, 7.5, 2, array['lactose']::text[], 'Com tomate e orégano vira lanche de respeito.', 'O queijo que não precisa de advogado.', 'RJ', 'base'),
  ('Café sem açúcar', 'cafe sem acucar', array['café sem açúcar','cafe preto','café preto','café']::text[], 5, 8, 0, '{}'::text[], 'Já é perfeito. Não estraga com açúcar.', 'Cinco calorias e um abraço na alma.', 'RJ', 'base'),
  ('Água de coco', 'agua de coco', array['água de coco','agua de coco']::text[], 90, 8, 0, '{}'::text[], 'Hidrata melhor que muito isotônico caro.', 'A natureza fez, você só bebeu. Aprovado.', 'RJ', 'base'),
  ('Suco natural', 'suco natural', array['suco natural','suco de laranja','suco']::text[], 160, 6, 0.5, array['acucar']::text[], 'Comer a fruta inteira ganha: mesma doçura, com fibra.', 'É fruta, mas sem a fibra vira açúcar com boa reputação.', 'RJ', 'base'),
  ('Açaí na tigela', 'acai na tigela', array['açaí','acai']::text[], 550, 5.5, 1, array['acucar']::text[], 'Açaí puro com banana e morango, sem leite ninho nem Nutella.', 'Começou como fruta amazônica e virou sobremesa com marketing fitness.', 'RJ', 'base'),
  ('Granola', 'granola', array['granola']::text[], 220, 6, 1, array['acucar','gluten']::text[], 'Duas colheres, não meia tigela: granola é tempero, não base.', 'Saudável no rótulo, calórica na tigela. Cuidado com a mão pesada.', 'RJ', 'base'),
  ('Pão integral', 'pao integral', array['pão integral','pao integral']::text[], 140, 7, 1, array['gluten']::text[], 'Com ovo ou atum, vira lanche completo.', 'Fibra de verdade, sem o drama do pão francês.', 'RJ', 'base'),
  ('Sanduíche natural', 'sanduiche natural', array['sanduíche natural','sanduiche natural']::text[], 350, 7, 2, array['gluten','ovo']::text[], 'Troca a maionese por iogurte temperado e sobe de nível.', 'Lanche de padaria com consciência. Aprovado com ressalvas.', 'RJ', 'base'),
  ('Sushi (8 peças)', 'sushi (8 pecas)', array['sushi','temaki']::text[], 350, 6.5, 2, array['peixe','sodio']::text[], 'Sashimi e rolls simples: menos cream cheese, mais peixe.', 'Peixe bom, arroz açucarado e shoyu salgado. Equilíbrio, réu.', 'RJ', 'base'),
  ('Sashimi', 'sashimi', array['sashimi']::text[], 200, 9, 3, array['peixe']::text[], 'Isso aqui já é a versão esperta do japonês.', 'Proteína pura, sem arroz pra atrapalhar.', 'RJ', 'base'),
  ('Poke', 'poke', array['poke']::text[], 520, 7, 2.5, array['peixe']::text[], 'Base de folhas ou metade do arroz e o prato fica redondo.', 'Saudável, mas a tigela é funda e o molho não é água.', 'RJ', 'base'),
  ('Pizza (2 fatias)', 'pizza (2 fatias)', array['pizza']::text[], 640, 3, 1.5, array['gluten','lactose','sodio']::text[], 'Uma fatia + salada grande, ou pizza de frigideira com massa fina.', 'Queijo derretido sobre arrependimento programado.', 'RJ', 'base'),
  ('Hambúrguer artesanal', 'hamburguer artesanal', array['hambúrguer','hamburguer','burger','x-burger','xburger','lanche']::text[], 780, 3, 2.5, array['carne','gluten','lactose','sodio']::text[], 'Burger caseiro de patinho, pão integral e salada de verdade.', 'Um sanduíche com a caloria de um almoço inteiro. E ainda pede batata.', 'RJ', 'base'),
  ('Batata frita', 'batata frita', array['batata frita','fritas']::text[], 450, 2, 0.5, array['fritura','sodio']::text[], 'Batata na airfryer com páprica: crocante sem nadar no óleo.', 'Batata que mergulhou no óleo e voltou outra pessoa.', 'RJ', 'base'),
  ('Pastel de feira', 'pastel de feira', array['pastel']::text[], 380, 2.5, 1, array['gluten','fritura']::text[], 'Pastel assado de forno com o mesmo recheio salva o domingo.', 'Massa frita com recheio de saudade e óleo reutilizado.', 'RJ', 'base'),
  ('Coxinha', 'coxinha', array['coxinha']::text[], 320, 2.5, 1, array['gluten','fritura','carne']::text[], 'Coxinha de batata-doce assada: o crime com menos pena.', 'Frango desfiado vestindo uma armadura de fritura.', 'RJ', 'base'),
  ('Esfiha', 'esfiha', array['esfiha','esfirra']::text[], 280, 4.5, 1.5, array['gluten','carne']::text[], 'Esfiha aberta de carne com salada do lado equilibra.', 'Das frituras de padaria, é a que tem melhor advogado.', 'RJ', 'base'),
  ('Cachorro-quente', 'cachorro-quente', array['cachorro-quente','cachorro quente','hot dog','hotdog']::text[], 550, 2, 1, array['gluten','ultra','sodio']::text[], 'Salsicha de frango, pão integral e vinagrete caprichado.', 'Salsicha é o mistério que ninguém quer resolver.', 'RJ', 'base'),
  ('Lasanha', 'lasanha', array['lasanha']::text[], 700, 3, 2, array['gluten','lactose','carne']::text[], 'Lasanha de berinjela ou de abobrinha mantém a alma do prato.', 'Camadas de massa, queijo e decisões questionáveis.', 'RJ', 'base'),
  ('Macarrão com molho', 'macarrao com molho', array['macarrão','macarrao','espaguete','penne']::text[], 550, 5, 1.5, array['gluten']::text[], 'Molho de tomate caseiro + frango desfiado e metade da porção.', 'Carboidrato com carisma. O problema é a terceira concha.', 'RJ', 'base'),
  ('Miojo', 'miojo', array['miojo','macarrão instantâneo']::text[], 420, 1, 1, array['gluten','ultra','sodio','fritura']::text[], 'Macarrão de verdade leva 8 minutos. Oito. Você consegue.', 'Três minutos pra fazer, três dias de sódio no corpo.', 'RJ', 'base'),
  ('Strogonoff', 'strogonoff', array['strogonoff','estrogonofe']::text[], 650, 4, 2.5, array['carne','lactose']::text[], 'Versão com iogurte no lugar do creme de leite engana todo mundo.', 'Frango nadando em creme de leite com batata palha de chapéu.', 'RJ', 'base'),
  ('Churrasco / picanha', 'churrasco / picanha', array['churrasco','picanha']::text[], 700, 4.5, 3, array['carne','sodio']::text[], 'Alcatra ou maminha magra + vinagrete e salada no prato.', 'Proteína, sim. Mas a gordura da picanha não é enfeite.', 'RJ', 'base'),
  ('Bacon', 'bacon', array['bacon']::text[], 270, 1.5, 1.5, array['carne','ultra','sodio']::text[], 'Um pouquinho pra dar gosto, não como ingrediente principal.', 'Gordura com perfume. Delicioso e indefensável.', 'RJ', 'base'),
  ('Linguiça', 'linguica', array['linguiça','linguica']::text[], 380, 2, 1.5, array['carne','ultra','sodio']::text[], 'Frango grelhado temperado entrega o churrasco sem o estrago.', 'Embutido é carne com ficha corrida.', 'RJ', 'base'),
  ('Presunto e peito de peru', 'presunto e peito de peru', array['presunto','peito de peru','mortadela']::text[], 120, 3, 1.5, array['carne','ultra','sodio']::text[], 'Frango desfiado temperado no lugar do fatiado.', 'Fatia fina, sódio grosso.', 'RJ', 'base'),
  ('Pão de queijo', 'pao de queijo', array['pão de queijo','pao de queijo']::text[], 280, 4, 1, array['lactose']::text[], 'Dois pãezinhos com café, não a cesta inteira da padaria.', 'Pequeno, fofo e calórico. Um golpe baixo da culinária mineira.', 'RJ', 'base'),
  ('Pão francês', 'pao frances', array['pão francês','pao frances','pãozinho','pão com manteiga']::text[], 220, 4, 1, array['gluten','lactose']::text[], 'Pão integral com ovo mexido segura até o almoço.', 'Casquinha crocante, miolo de carboidrato rápido.', 'RJ', 'base'),
  ('Bolo (fatia)', 'bolo (fatia)', array['bolo']::text[], 350, 2.5, 0.5, array['gluten','lactose','acucar','ovo']::text[], 'Bolo de banana com aveia mata a vontade sem o pico de açúcar.', 'Aniversário ou terça-feira, o estrago é o mesmo.', 'RJ', 'base'),
  ('Brigadeiro', 'brigadeiro', array['brigadeiro']::text[], 120, 1, 0, array['lactose','acucar']::text[], 'Um brigadeiro comido devagar vale mais que cinco no automático.', 'Uma bolinha de leite condensado com pretensões de sobremesa.', 'RJ', 'base'),
  ('Chocolate ao leite', 'chocolate ao leite', array['chocolate ao leite','chocolate']::text[], 270, 2.5, 0.5, array['lactose','acucar']::text[], 'Chocolate 70% cacau: dois quadradinhos e a vontade passa.', 'Açúcar com fantasia de cacau.', 'RJ', 'base'),
  ('Chocolate 70% cacau', 'chocolate 70% cacau', array['chocolate 70','chocolate amargo','chocolate meio amargo']::text[], 170, 6, 0.5, array['acucar']::text[], 'Já é a versão adulta da vontade de doce.', 'Amargo o suficiente pra você comer pouco. Estratégia.', 'RJ', 'base'),
  ('Sorvete', 'sorvete', array['sorvete']::text[], 300, 2, 0.5, array['lactose','acucar']::text[], 'Banana congelada batida vira sorvete cremoso sem açúcar.', 'Creme gelado de açúcar. O verão não é desculpa, réu.', 'RJ', 'base'),
  ('Milkshake', 'milkshake', array['milkshake','milk shake']::text[], 650, 1.5, 1, array['lactose','acucar']::text[], 'Shake de whey com banana e gelo: mesma cremosidade, outro destino.', 'Um sorvete que desistiu de ser sólido pra descer mais rápido.', 'RJ', 'base'),
  ('Refrigerante', 'refrigerante', array['refrigerante','coca-cola','coca cola','guaraná','fanta','sprite']::text[], 150, 0.5, 0, array['acucar','ultra']::text[], 'Água com gás e limão: o gás continua, o açúcar some.', 'Açúcar líquido com bolhas. Nem mastigar você mastiga.', 'RJ', 'base'),
  ('Cerveja', 'cerveja', array['cerveja','long neck','latinha']::text[], 150, 1.5, 0, array['alcool','gluten']::text[], 'Uma só, comendo junto — e água entre uma e outra.', 'Pão líquido. E ninguém para na primeira, sejamos honestos.', 'RJ', 'base'),
  ('Vinho (taça)', 'vinho (taca)', array['vinho']::text[], 125, 3, 0, array['alcool']::text[], 'Uma taça com a comida, não a garrafa com a conversa.', 'Uva fermentada com status. Continua sendo álcool, réu.', 'RJ', 'base'),
  ('Caipirinha', 'caipirinha', array['caipirinha']::text[], 300, 1, 0, array['alcool','acucar']::text[], 'Caipirinha sem açúcar ou com adoçante corta metade do crime.', 'Limão, cachaça e uma colherada de açúcar disfarçada de festa.', 'RJ', 'base'),
  ('Energético', 'energetico', array['energético','energetico','red bull','monster']::text[], 160, 1, 0, array['acucar','ultra']::text[], 'Café preto gelado acorda sem o pico de açúcar.', 'Cafeína com açúcar e marketing de esporte radical.', 'RJ', 'base'),
  ('Biscoito recheado', 'biscoito recheado', array['biscoito recheado','bolacha recheada','oreo','passatempo']::text[], 480, 1, 0.5, array['gluten','acucar','ultra']::text[], 'Pipoca caseira ou castanhas: crocância sem o recheio de gordura.', 'Dois biscoitos abraçando gordura hidrogenada.', 'RJ', 'base'),
  ('Salgadinho de pacote', 'salgadinho de pacote', array['salgadinho','chips','doritos','cheetos','ruffles']::text[], 500, 1, 0.5, array['ultra','sodio','fritura']::text[], 'Pipoca com páprica ou grão-de-bico crocante na airfryer.', 'Ar temperado com sódio. O pacote acaba e a fome não.', 'RJ', 'base'),
  ('Nuggets', 'nuggets', array['nuggets','nugget']::text[], 320, 2.5, 1.5, array['carne','gluten','fritura','ultra']::text[], 'Tirinhas de frango empanadas em casa e assadas.', 'Frango que passou por um processo que ninguém quer ver.', 'RJ', 'base'),
  ('Salsicha', 'salsicha', array['salsicha']::text[], 180, 1.5, 1, array['carne','ultra','sodio']::text[], 'Frango desfiado temperado faz o mesmo papel no molho.', 'O embutido mais misterioso do mercado.', 'RJ', 'base'),
  ('Maionese', 'maionese', array['maionese']::text[], 200, 2, 0, array['ovo','ultra']::text[], 'Iogurte com mostarda e limão: cremoso e leve.', 'Óleo batido com ovo fingindo ser molho inocente.', 'RJ', 'base'),
  ('Farofa', 'farofa', array['farofa']::text[], 280, 3.5, 0.5, array['gluten']::text[], 'Farofa de aveia ou só duas colheres da tradicional.', 'Mandioca frita na manteiga. Acompanhamento com caloria de prato.', 'RJ', 'base'),
  ('Mandioca frita', 'mandioca frita', array['mandioca frita','aipim frito']::text[], 400, 3, 0.5, array['fritura']::text[], 'Mandioca cozida ou na airfryer mantém o sabor.', 'Raiz boa que caiu na fritura e se perdeu.', 'RJ', 'base'),
  ('Acarajé', 'acaraje', array['acarajé','acaraje']::text[], 550, 3, 1.5, array['fritura','sodio']::text[], 'Um acarajé dividindo com alguém já mata a vontade.', 'Bolinho frito no dendê com recheio de história — e de caloria.', 'RJ', 'base'),
  ('Parmegiana', 'parmegiana', array['parmegiana','à parmegiana']::text[], 800, 2.5, 2.5, array['carne','gluten','lactose','fritura']::text[], 'Frango grelhado com molho de tomate e queijo por cima, sem empanar.', 'Carne empanada, frita e afogada em queijo. Crime em três atos.', 'RJ', 'base'),
  ('Yakisoba', 'yakisoba', array['yakisoba']::text[], 600, 4.5, 2, array['gluten','sodio']::text[], 'Mais legumes e frango, menos macarrão e molho.', 'Legume tem, mas o molho e o macarrão mandam no prato.', 'RJ', 'base'),
  ('Churros', 'churros', array['churros']::text[], 400, 1.5, 0.5, array['gluten','acucar','fritura','lactose']::text[], 'Um churros dividido a dois, sem o pote de doce de leite.', 'Massa frita enrolada em açúcar. O parque de diversões cobra caro.', 'RJ', 'base'),
  ('Pudim', 'pudim', array['pudim']::text[], 320, 2, 1, array['lactose','acucar','ovo']::text[], 'Uma fatia fina, comido sentado e sem pressa.', 'Leite condensado com calda de açúcar. Redundância doce.', 'RJ', 'base'),
  ('Croissant', 'croissant', array['croissant']::text[], 330, 2.5, 1, array['gluten','lactose']::text[], 'Pão integral com queijo minas entrega o café da manhã.', 'Folhas de massa e manteiga. Elegante e indefensável.', 'RJ', 'base'),
  ('Donut / rosquinha', 'donut / rosquinha', array['donut','rosquinha','sonho']::text[], 380, 1.5, 0.5, array['gluten','acucar','fritura']::text[], 'Bolo de banana com aveia mata a vontade de doce do café.', 'Fritura com cobertura de açúcar. O combo completo do arrependimento.', 'RJ', 'base'),
  ('Panqueca com calda', 'panqueca com calda', array['panqueca']::text[], 450, 3, 1, array['gluten','acucar','lactose','ovo']::text[], 'Panqueca de banana com aveia e canela, sem calda.', 'Café da manhã de filme americano, caloria de sobremesa.', 'RJ', 'base'),
  ('Cereal açucarado', 'cereal acucarado', array['cereal','sucrilhos','nescau cereal']::text[], 220, 2.5, 0.5, array['gluten','acucar','ultra']::text[], 'Aveia com banana e canela: crocante, doce e honesto.', 'Doce disfarçado de café da manhã de criança.', 'RJ', 'base'),
  ('Achocolatado', 'achocolatado', array['achocolatado','nescau','toddy','toddynho']::text[], 200, 2, 1, array['lactose','acucar','ultra']::text[], 'Leite com cacau em pó e um fio de mel.', 'Leite com açúcar e cor de chocolate.', 'RJ', 'base'),
  ('Pasta de amendoim', 'pasta de amendoim', array['pasta de amendoim','amendoim']::text[], 190, 7.5, 1.5, '{}'::text[], 'Uma colher de sopa, não três: ela é densa que nem tijolo.', 'Gordura boa e proteína — e uma bomba calórica em colheradas.', 'RJ', 'base'),
  ('Queijo mussarela', 'queijo mussarela', array['mussarela','muçarela','queijo coalho','queijo']::text[], 170, 4.5, 2, array['lactose','sodio']::text[], 'Queijo minas ou ricota temperada no lugar.', 'Derrete bonito, pesa no prato.', 'RJ', 'base'),
  ('Frango frito / à passarinho', 'frango frito / a passarinho', array['frango frito','frango à passarinho','frango empanado']::text[], 550, 3, 2.5, array['carne','fritura','gluten']::text[], 'Frango na airfryer com tempero forte: crocante sem óleo.', 'Frango bom estragado pela fritura. Uma pena, literalmente.', 'RJ', 'base'),
  ('Arroz branco (prato)', 'arroz branco (prato)', array['arroz branco','arroz']::text[], 260, 6, 1, '{}'::text[], 'Arroz integral ou metade arroz, metade legumes.', 'Sozinho é só energia rápida. Com feijão, vira dupla respeitável.', 'RJ', 'base'),
  ('Água', 'agua', array['água','agua']::text[], 0, 10, 0, '{}'::text[], 'Continue. É o único réu com ficha limpa aqui.', 'Zero caloria, zero culpa, 100% absolvida.', 'RJ', 'base'),
  ('Chá sem açúcar', 'cha sem acucar', array['chá','cha']::text[], 2, 9, 0, '{}'::text[], 'Já é perfeito assim.', 'Quentinho, leve e sem açúcar. O tribunal sorri.', 'RJ', 'base'),
  ('Moqueca', 'moqueca', array['moqueca']::text[], 550, 6, 2.5, array['peixe','sodio']::text[], 'Moqueca com arroz integral e pirão leve: metade do dendê, todo o respeito.', 'Peixe no dendê com leite de coco. Patrimônio nacional e caloria com sotaque baiano.', 'RJ', 'base'),
  ('Escondidinho', 'escondidinho', array['escondidinho']::text[], 600, 4, 2.5, array['carne','lactose','sodio']::text[], 'Escondidinho de frango com purê de abóbora corta um terço do estrago.', 'Purê por cima, carne seca por baixo, queijo pra selar o crime. Escondido só o arrependimento.', 'RJ', 'base'),
  ('Torta de maçã', 'torta de maca', array['torta de maçã','apple pie']::text[], 320, 3, 0.5, array['gluten','acucar','lactose']::text[], 'Maçã assada com canela entrega o perfume sem a massa amanteigada.', 'Maçã disfarçada de sobremesa de desenho animado: a fruta entrou, o açúcar mandou.', 'RJ', 'base'),
  ('Costelinha de porco', 'costelinha de porco', array['costelinha de porco','costelinha','baby back ribs']::text[], 650, 3.5, 2.5, array['carne','sodio']::text[], 'Costelinha sem molho agridoce e com salada grande do lado.', 'Osso, gordura e molho doce: o trio que faz o guardanapo pedir demissão.', 'RJ', 'base'),
  ('Baklava', 'baklava', array['baklava']::text[], 330, 2, 0.5, array['gluten','acucar']::text[], 'Um pedaço pequeno com chá sem açúcar, não a bandeja inteira.', 'Folhas de massa nadando em mel. Elegância turca, açúcar de feira.', 'RJ', 'base'),
  ('Carpaccio de carne', 'carpaccio de carne', array['carpaccio']::text[], 220, 7, 2.5, array['carne']::text[], 'Com rúcula e lascas de parmesão, já é entrada de gente fina.', 'Carne crua fatiada fina com pose de restaurante caro. Leve, proteica, absolvida.', 'RJ', 'base'),
  ('Steak tartare', 'steak tartare', array['steak tartare','tartare de carne']::text[], 350, 5, 2.5, array['carne','ovo','sodio']::text[], 'Sem a gema e com torrada integral, vira entrada respeitável.', 'Carne crua temperada com gema por cima. Coragem culinária, réu.', 'RJ', 'base'),
  ('Salada de beterraba', 'salada de beterraba', array['salada de beterraba','beet salad']::text[], 240, 8.5, 1, '{}'::text[], 'Com queijo de cabra e nozes vira prato de restaurante.', 'Beterraba com autoestima de salada gourmet. O tribunal aprova a cor.', 'RJ', 'base'),
  ('Bibimbap', 'bibimbap', array['bibimbap']::text[], 600, 6, 2, array['carne','ovo','sodio']::text[], 'Metade do arroz e o dobro dos legumes: o bowl continua lindo.', 'Arroz coreano com legumes, carne e ovo. Colorido, completo e com molho que não é água.', 'RJ', 'base'),
  ('Pudim de pão', 'pudim de pao', array['pudim de pão','bread pudding']::text[], 380, 2.5, 1, array['gluten','lactose','acucar','ovo']::text[], 'Uma fatia fina com café sem açúcar equilibra a doçura.', 'Pão velho que virou sobremesa com leite condensado. Reciclagem calórica.', 'RJ', 'base'),
  ('Burrito', 'burrito', array['burrito']::text[], 600, 4.5, 2.5, array['gluten','carne','lactose','sodio']::text[], 'Burrito no prato, sem a tortilha gigante, corta 200 kcal fácil.', 'Um cobertor de tortilha enrolando arroz, carne e queijo. Abraço que pesa.', 'RJ', 'base'),
  ('Bruschetta', 'bruschetta', array['bruschetta','brusqueta']::text[], 260, 6, 1, array['gluten']::text[], 'Pão integral torrado com tomate e manjericão: mesma Itália, menos culpa.', 'Tomate sobre pão torrado com sotaque italiano. Simples e honesta.', 'RJ', 'base'),
  ('Salada caesar', 'salada caesar', array['salada caesar','caesar']::text[], 420, 5.5, 2, array['gluten','lactose','carne','sodio']::text[], 'Molho de iogurte com mostarda no lugar do caesar clássico.', 'Alface que foi à festa e voltou com molho, crouton e parmesão. Salada só no nome.', 'RJ', 'base'),
  ('Cannoli', 'cannoli', array['cannoli']::text[], 320, 2, 1, array['gluten','lactose','acucar']::text[], 'Um cannoli comido devagar, sem repetir a bandeja.', 'Tubinho crocante recheado de ricota doce. A Sicília sabe ser cruel.', 'RJ', 'base'),
  ('Salada caprese', 'salada caprese', array['salada caprese','caprese']::text[], 280, 8, 1.5, array['lactose']::text[], 'Já é a salada esperta: só modera no azeite.', 'Tomate, mussarela de búfala e manjericão. A Itália em três cores, absolvida.', 'RJ', 'base'),
  ('Bolo de cenoura', 'bolo de cenoura', array['bolo de cenoura']::text[], 380, 3, 0.5, array['gluten','acucar','lactose','ovo']::text[], 'Fatia fina e cobertura só por cima, não afogando o bolo.', 'Cenoura no nome, chocolate na cobertura e açúcar no comando. Clássico brasileiro do crime.', 'RJ', 'base'),
  ('Ceviche', 'ceviche', array['ceviche']::text[], 220, 8.5, 2.5, array['peixe','sodio']::text[], 'Isso aqui já é a escolha esperta do cardápio peruano.', 'Peixe cru no limão com cebola roxa. Fresco, proteico e sem fritura. Raro.', 'RJ', 'base'),
  ('Cheesecake', 'cheesecake', array['cheesecake','torta de queijo']::text[], 380, 2.5, 1.5, array['gluten','lactose','acucar']::text[], 'Versão com iogurte grego e calda de morango sem açúcar.', 'Queijo que virou sobremesa com base de biscoito. Denso em todos os sentidos.', 'RJ', 'base'),
  ('Tábua de queijos', 'tabua de queijos', array['tábua de queijos','cheese plate']::text[], 450, 4, 2, array['lactose','sodio']::text[], 'Três pedaços pequenos + uva e castanhas: degustação, não jantar.', 'Queijo em formato de evento social. Cada lasquinha conta, réu.', 'RJ', 'base'),
  ('Curry de frango', 'curry de frango', array['curry de frango','frango ao curry','curry']::text[], 550, 5.5, 2.5, array['carne','sodio']::text[], 'Curry com leite de coco light e arroz integral equilibra o prato.', 'Frango no molho perfumado que pede arroz — e o arroz pede repeteco.', 'RJ', 'base'),
  ('Quesadilla de frango', 'quesadilla de frango', array['quesadilla']::text[], 520, 4, 2.5, array['gluten','lactose','carne','sodio']::text[], 'Tortilha integral e metade do queijo: continua derretendo.', 'Queijo derretido entre tortilhas com frango de coadjuvante.', 'RJ', 'base'),
  ('Asinha de frango frita', 'asinha de frango frita', array['asinha de frango','asa de frango','chicken wings','tulipa de frango','asinha']::text[], 420, 3, 2.5, array['carne','fritura','sodio']::text[], 'Asinha na airfryer com páprica defumada: crocante sem nadar no óleo.', 'Pele crocante, osso e molho. Você come dez e jura que foi só um petisco.', 'RJ', 'base'),
  ('Bolo de chocolate', 'bolo de chocolate', array['bolo de chocolate']::text[], 420, 2, 0.5, array['gluten','lactose','acucar','ovo']::text[], 'Fatia fina com morangos do lado: o chocolate continua protagonista.', 'Chocolate em camadas com recheio e cobertura. O bolo que não conhece a palavra ''leve''.', 'RJ', 'base'),
  ('Mousse de chocolate', 'mousse de chocolate', array['mousse de chocolate','mousse']::text[], 300, 2, 1, array['lactose','acucar','ovo']::text[], 'Mousse de chocolate 70% com iogurte grego engana muito bem.', 'Ar de chocolate com açúcar. Leve na colher, pesado no veredito.', 'RJ', 'base'),
  ('Sopa cremosa de mariscos', 'sopa cremosa de mariscos', array['sopa cremosa de mariscos','clam chowder','sopa de mariscos']::text[], 420, 4.5, 2, array['peixe','lactose','sodio']::text[], 'Versão com leite desnatado e mais legumes mantém a cremosidade.', 'Creme de leite com mariscos dentro de um pão. Sopa ou sobremesa salgada?', 'RJ', 'base'),
  ('Sopa cremosa de lagosta', 'sopa cremosa de lagosta', array['sopa de lagosta','lobster bisque']::text[], 450, 4, 2, array['peixe','lactose','sodio']::text[], 'Uma concha pequena como entrada, não a panela inteira.', 'Lagosta batida em creme com pose francesa. Rica no sabor e na caloria.', 'RJ', 'base'),
  ('Sanduíche clube', 'sanduiche clube', array['sanduíche clube','club sandwich']::text[], 560, 4.5, 2.5, array['gluten','carne','ovo','sodio']::text[], 'Pão integral, sem bacon e maionese trocada por iogurte.', 'Três andares de pão com frango, ovo e bacon. Arquitetura calórica.', 'RJ', 'base'),
  ('Bolinho de caranguejo', 'bolinho de caranguejo', array['bolinho de caranguejo','crab cakes','crab cake']::text[], 380, 4, 2, array['peixe','fritura','gluten']::text[], 'Bolinho assado com salada de repolho do lado.', 'Caranguejo empanado e frito. O mar pediu pra não ser tratado assim.', 'RJ', 'base'),
  ('Crème brûlée', 'creme brulee', array['crème brûlée','creme brulee','crème brulee']::text[], 320, 2.5, 1, array['lactose','acucar','ovo']::text[], 'Um potinho pequeno, comido devagar, com café sem açúcar.', 'Creme com casquinha de açúcar queimado. Você quebra a casca e a dieta junto.', 'RJ', 'base'),
  ('Croque-madame', 'croque-madame', array['croque-madame','croque madame','croque-monsieur']::text[], 550, 3.5, 2.5, array['gluten','lactose','carne','ovo','sodio']::text[], 'Misto quente simples com ovo pochê entrega 80% da experiência.', 'Misto quente francês com molho branco e ovo de chapéu. Exagero com sotaque.', 'RJ', 'base'),
  ('Cupcake', 'cupcake', array['cupcake','cup cake']::text[], 300, 2, 0.5, array['gluten','lactose','acucar','ovo']::text[], 'Um cupcake dividido a dois, sem a montanha de cobertura.', 'Bolo em miniatura com cobertura desproporcional. Pequeno só no tamanho.', 'RJ', 'base'),
  ('Guioza', 'guioza', array['guioza','gyoza','dumplings','dumpling','jiaozi']::text[], 320, 5, 1.5, array['gluten','carne','sodio']::text[], 'Guioza no vapor em vez do grelhado no óleo corta metade da gordura.', 'Pastelzinho oriental selado na frigideira. Seis unidades somem sem você ver.', 'RJ', 'base'),
  ('Edamame', 'edamame', array['edamame']::text[], 140, 9, 2, '{}'::text[], 'Com uma pitada de sal grosso, já é o petisco perfeito.', 'Soja verde na vagem: proteína de petisco sem ficha criminal.', 'RJ', 'base'),
  ('Ovos beneditinos', 'ovos beneditinos', array['ovos beneditinos','eggs benedict','ovo beneditino']::text[], 450, 5, 2, array['ovo','gluten','lactose']::text[], 'Molho holandês trocado por iogurte com limão salva o brunch.', 'Ovo pochê sobre muffin com molho de manteiga. Brunch de hotel, caloria de almoço.', 'RJ', 'base'),
  ('Escargot', 'escargot', array['escargot','escargots']::text[], 200, 6, 2, array['lactose']::text[], 'Seis unidades com salada do lado, sem mergulhar pão na manteiga.', 'Caracol na manteiga de alho. Coragem alta, caloria moderada.', 'RJ', 'base'),
  ('Falafel', 'falafel', array['falafel']::text[], 330, 6.5, 1.5, array['fritura']::text[], 'Falafel assado com homus e salada vira refeição completa e leve.', 'Bolinho de grão-de-bico frito. Vegetariano não é sinônimo de leve, réu.', 'RJ', 'base'),
  ('Filé mignon', 'file mignon', array['filé mignon','filet mignon']::text[], 450, 6, 3, array['carne','sodio']::text[], 'Grelhado com legumes, sem molho de queijo, é proteína de luxo.', 'O corte mais macio e um dos mais magros. O tribunal respeita — sem a manteiga por cima.', 'RJ', 'base'),
  ('Peixe com fritas', 'peixe com fritas', array['peixe com fritas','fish and chips']::text[], 750, 2.5, 2, array['peixe','fritura','gluten','sodio']::text[], 'Peixe grelhado com batata na airfryer mantém a alma britânica.', 'Peixe empanado com batata frita: o óleo foi o ingrediente principal.', 'RJ', 'base'),
  ('Foie gras', 'foie gras', array['foie gras']::text[], 450, 2, 1.5, array['carne']::text[], 'Uma fatia fina como entrada, sem torrada amanteigada do lado.', 'Fígado gordo de pato em formato de luxo. Gordura com passaporte francês.', 'RJ', 'base'),
  ('Sopa de cebola gratinada', 'sopa de cebola gratinada', array['sopa de cebola','french onion soup']::text[], 380, 5, 1.5, array['gluten','lactose','sodio']::text[], 'Sem a torrada gratinada por cima, vira sopa leve de verdade.', 'Cebola caramelizada com queijo derretido de tampa. Sopa com chapéu calórico.', 'RJ', 'base'),
  ('Rabanada', 'rabanada', array['rabanada','french toast']::text[], 300, 2.5, 1, array['gluten','lactose','acucar','ovo']::text[], 'Rabanada de forno com canela, sem fritar e sem açúcar por cima.', 'Pão embebido em leite e ovo, frito e açucarado. Natal em forma de veredito.', 'RJ', 'base'),
  ('Lula frita', 'lula frita', array['lula frita','lula à dorê','fried calamari']::text[], 420, 3.5, 2, array['peixe','fritura','gluten']::text[], 'Lula grelhada com limão entrega o mar sem a armadura de farinha.', 'Anéis de lula empanados: o petisco que some antes da cerveja chegar.', 'RJ', 'base'),
  ('Arroz frito', 'arroz frito', array['arroz frito','fried rice','yakimeshi']::text[], 520, 4.5, 1.5, array['ovo','sodio']::text[], 'Metade arroz integral, metade legumes picados: continua soltinho.', 'Arroz que foi pra frigideira com ovo e shoyu. Sabor alto, sódio idem.', 'RJ', 'base'),
  ('Frozen yogurt', 'frozen yogurt', array['frozen yogurt','sorvete de iogurte']::text[], 220, 4, 1.5, array['lactose','acucar']::text[], 'Com frutas frescas em vez de calda e granola, vira sobremesa leve.', 'Iogurte gelado com pose de saudável e calda de sorvete.', 'RJ', 'base'),
  ('Pão de alho', 'pao de alho', array['pão de alho','garlic bread']::text[], 300, 3.5, 1, array['gluten','lactose']::text[], 'Um pedaço só, com azeite e alho em vez de manteiga.', 'O acompanhamento do churrasco que rouba a cena e as calorias.', 'RJ', 'base'),
  ('Nhoque', 'nhoque', array['nhoque','gnocchi']::text[], 520, 4.5, 1.5, array['gluten','lactose']::text[], 'Nhoque de batata-doce com molho de tomate caseiro equilibra.', 'Bolinhas de batata e farinha que pedem molho cremoso. Conforto que pesa.', 'RJ', 'base'),
  ('Salada grega', 'salada grega', array['salada grega','greek salad']::text[], 320, 8, 1.5, array['lactose','sodio']::text[], 'Já é salada de verdade: só modera no queijo feta e no azeite.', 'Tomate, pepino, azeitona e feta. A Grécia absolvida pelo tribunal.', 'RJ', 'base'),
  ('Misto quente', 'misto quente', array['misto quente']::text[], 450, 3.5, 2, array['gluten','lactose','carne','sodio']::text[], 'Pão integral com queijo minas e tomate: misto com consciência.', 'Presunto e queijo derretido no pão de forma. Simples, nostálgico e salgado.', 'RJ', 'base'),
  ('Salmão grelhado', 'salmao grelhado', array['salmão grelhado','salmão']::text[], 350, 9, 3, array['peixe']::text[], 'Com legumes grelhados é o prato que o tribunal emoldura.', 'Ômega 3, proteína e pose de restaurante caro. Absolvido com louvor.', 'RJ', 'base'),
  ('Guacamole', 'guacamole', array['guacamole']::text[], 180, 8.5, 0.5, '{}'::text[], 'Com palitos de cenoura e pepino em vez de nachos, vira petisco leve.', 'Abacate amassado com limão e coentro. Gordura boa com sotaque mexicano.', 'RJ', 'base'),
  ('Homus', 'homus', array['homus','hummus','pasta de grão-de-bico']::text[], 200, 8, 1.5, '{}'::text[], 'Com pão sírio integral e legumes crus, segura a tarde toda.', 'Pasta de grão-de-bico com tahine: proteína vegetal cremosa e respeitada.', 'RJ', 'base'),
  ('Sopa de missô', 'sopa de misso', array['sopa de missô','missô','misso','miso soup']::text[], 90, 8.5, 1, array['sodio']::text[], 'Já é leve: só não transforma em rodízio de tigelas.', 'Caldo japonês com tofu e alga. Noventa calorias de pura educação.', 'RJ', 'base'),
  ('Mexilhões', 'mexilhoes', array['mexilhões','mexilhão','mussels']::text[], 220, 8, 2.5, array['peixe','sodio']::text[], 'No vapor com limão e ervas, sem molho de creme.', 'Frutos do mar na concha: proteína magra com teatro de restaurante.', 'RJ', 'base'),
  ('Nachos', 'nachos', array['nachos']::text[], 550, 2.5, 1.5, array['lactose','sodio','fritura']::text[], 'Nachos caseiros de tortilha assada com guacamole e pico de gallo.', 'Tortilha frita com queijo derretido por cima. Compartilhar é a única defesa.', 'RJ', 'base'),
  ('Anéis de cebola', 'aneis de cebola', array['anéis de cebola','anel de cebola','onion rings']::text[], 400, 2, 0.5, array['fritura','gluten','sodio']::text[], 'Cebola na airfryer com farinha panko fica crocante sem óleo.', 'Cebola vestindo armadura de fritura. O legume virou petisco de bar.', 'RJ', 'base'),
  ('Ostras', 'ostras', array['ostras','ostra','oysters']::text[], 120, 8.5, 2, array['peixe','sodio']::text[], 'Com limão e nada de molho cremoso: perfeitas assim.', 'Cruas, geladas e proteicas. Luxo leve que o tribunal aprova.', 'RJ', 'base'),
  ('Pad thai', 'pad thai', array['pad thai']::text[], 580, 5, 2, array['ovo','sodio','acucar']::text[], 'Mais broto de feijão e legumes, menos macarrão e molho agridoce.', 'Macarrão de arroz tailandês com amendoim e molho doce. Equilíbrio delicado, réu.', 'RJ', 'base'),
  ('Paella', 'paella', array['paella']::text[], 650, 5.5, 2.5, array['peixe','carne','sodio']::text[], 'Uma concha generosa com salada do lado, sem repetir a panela.', 'Arroz espanhol com frutos do mar e açafrão. Festa na panela, caloria no prato.', 'RJ', 'base'),
  ('Panna cotta', 'panna cotta', array['panna cotta']::text[], 300, 2.5, 1, array['lactose','acucar']::text[], 'Versão com iogurte e calda de frutas vermelhas sem açúcar.', 'Creme cozido que balança no prato. Elegante e açucarado na mesma medida.', 'RJ', 'base'),
  ('Pato de Pequim', 'pato de pequim', array['pato de pequim','peking duck','pato laqueado']::text[], 600, 3.5, 2.5, array['carne','sodio','acucar']::text[], 'Sem a pele crocante e com mais pepino e cebolinha no wrap.', 'Pele crocante laqueada com molho doce. Cerimônia chinesa, veredito ocidental.', 'RJ', 'base'),
  ('Pho', 'pho', array['pho','sopa vietnamita']::text[], 420, 6.5, 2.5, array['carne','sodio']::text[], 'Mais ervas e broto, menos macarrão: o caldo continua perfumado.', 'Sopa vietnamita de macarrão com ervas frescas. Leve, quente e respeitável.', 'RJ', 'base'),
  ('Bisteca de porco', 'bisteca de porco', array['bisteca de porco','bisteca','pork chop']::text[], 480, 5, 3, array['carne','sodio']::text[], 'Bisteca grelhada sem a gordura da borda, com couve refogada.', 'Porco com osso e gordura na borda. Proteína séria com acompanhante polêmico.', 'RJ', 'base'),
  ('Poutine', 'poutine', array['poutine']::text[], 700, 2, 1.5, array['fritura','lactose','sodio']::text[], 'Batata na airfryer com um pouco de queijo e molho leve: homenagem, não réplica.', 'Batata frita com queijo e molho por cima. O Canadá pediu desculpas em forma de prato.', 'RJ', 'base'),
  ('Prime rib', 'prime rib', array['prime rib','costela bovina']::text[], 750, 3.5, 3, array['carne','sodio']::text[], 'Fatia fina sem a gordura aparente, com salada grande do lado.', 'Costela bovina marmorizada: gordura infiltrada com nome em inglês.', 'RJ', 'base'),
  ('Sanduíche de porco desfiado', 'sanduiche de porco desfiado', array['porco desfiado','pulled pork']::text[], 620, 3.5, 2.5, array['gluten','carne','sodio','acucar']::text[], 'Porco desfiado magro no pão integral, sem molho barbecue açucarado.', 'Porco desfiado com molho doce no pão brioche. Churrasco americano em formato sanduíche.', 'RJ', 'base'),
  ('Lámen', 'lamen', array['lámen','lamen','ramen']::text[], 520, 4.5, 2, array['gluten','carne','ovo','sodio']::text[], 'Caldo caseiro com menos shoyu e mais legumes salva a tigela.', 'Macarrão no caldo com ovo e porco. Conforto japonês com sódio de sobra.', 'RJ', 'base'),
  ('Ravioli', 'ravioli', array['ravioli','ravióli']::text[], 540, 4.5, 2, array['gluten','lactose','ovo']::text[], 'Ravioli de ricota com espinafre e molho de tomate leve.', 'Massinha recheada que pede molho cremoso. Cada unidade é um pequeno veredito.', 'RJ', 'base'),
  ('Risoto', 'risoto', array['risoto','risotto']::text[], 560, 5, 1.5, array['lactose','sodio']::text[], 'Risoto de legumes com metade do parmesão mantém a cremosidade.', 'Arroz cremoso mexido com manteiga e queijo. Paciência italiana, caloria idem.', 'RJ', 'base'),
  ('Samosa', 'samosa', array['samosa']::text[], 300, 3, 1, array['gluten','fritura']::text[], 'Samosa assada de legumes com chutney de hortelã.', 'Pastel indiano triangular frito com batata temperada. Primo do pastel de feira.', 'RJ', 'base'),
  ('Vieiras', 'vieiras', array['vieiras','vieira','scallops']::text[], 200, 8.5, 2.5, array['peixe']::text[], 'Seladas na frigideira com um fio de azeite: perfeitas assim.', 'Frutos do mar delicados e proteicos. O tribunal quase sorri.', 'RJ', 'base'),
  ('Salada de algas', 'salada de algas', array['salada de algas','seaweed salad','wakame']::text[], 120, 8.5, 1, array['sodio','acucar']::text[], 'Já é leve: só cuidado com o molho agridoce que vem junto.', 'Alga temperada verdinha de restaurante japonês. Leveza com sódio escondido.', 'RJ', 'base'),
  ('Camarão com polenta', 'camarao com polenta', array['camarão com polenta','shrimp and grits']::text[], 480, 5.5, 2.5, array['peixe','lactose','sodio']::text[], 'Polenta mole com menos queijo e camarão grelhado equilibra.', 'Camarão sobre polenta cremosa: o sul dos EUA em forma de conforto.', 'RJ', 'base'),
  ('Espaguete à bolonhesa', 'espaguete a bolonhesa', array['espaguete à bolonhesa','bolonhesa','spaghetti bolognese']::text[], 650, 4.5, 2.5, array['gluten','carne']::text[], 'Molho com patinho moído e metade da porção de massa.', 'Massa com molho de carne que todo mundo repete. A segunda concha é o crime.', 'RJ', 'base'),
  ('Espaguete à carbonara', 'espaguete a carbonara', array['espaguete à carbonara','carbonara','spaghetti carbonara']::text[], 700, 3.5, 2.5, array['gluten','carne','lactose','ovo','sodio']::text[], 'Versão com iogurte e bacon em dose homeopática engana bem.', 'Gema, queijo e bacon abraçando a massa. Roma não foi construída com moderação.', 'RJ', 'base'),
  ('Rolinho primavera', 'rolinho primavera', array['rolinho primavera','spring roll','harumaki']::text[], 280, 4, 1, array['gluten','fritura']::text[], 'Rolinho no vapor ou na airfryer mantém a crocância sem o óleo.', 'Legumes enrolados em massa fina e fritos. O recheio é inocente, a casca nem tanto.', 'RJ', 'base'),
  ('Bife grelhado', 'bife grelhado', array['bife grelhado','bife','steak']::text[], 420, 7, 3, array['carne','sodio']::text[], 'Bife magro com salada e legumes: proteína de respeito.', 'Carne grelhada sem fritura e sem molho. Simples, proteico, absolvido.', 'RJ', 'base'),
  ('Tacos', 'tacos', array['tacos','taco']::text[], 450, 4.5, 2, array['gluten','carne','lactose','sodio']::text[], 'Taco de frango com tortilha de milho e muita salada dentro.', 'Tortilha dobrada com carne, queijo e molho. Comer sem sujar a roupa é o verdadeiro desafio.', 'RJ', 'base'),
  ('Takoyaki', 'takoyaki', array['takoyaki']::text[], 380, 4, 1.5, array['gluten','peixe','ovo','sodio']::text[], 'Quatro bolinhas com salada do lado, sem afogar no molho.', 'Bolinhas japonesas de polvo com molho e maionese. Petisco de feira com passaporte.', 'RJ', 'base'),
  ('Tiramisu', 'tiramisu', array['tiramisu','tiramisù']::text[], 340, 2.5, 1, array['lactose','acucar','ovo','gluten']::text[], 'Fatia fina com café sem açúcar: o amargo equilibra o doce.', 'Mascarpone, café e cacau em camadas. Sobremesa italiana que não pede licença.', 'RJ', 'base'),
  ('Tartare de atum', 'tartare de atum', array['tartare de atum','tuna tartare']::text[], 240, 8, 2.5, array['peixe','sodio']::text[], 'Com abacate e sem torrada amanteigada, é entrada exemplar.', 'Atum cru picado temperado. Proteína fresca com pose de alta gastronomia.', 'RJ', 'base'),
  ('Waffle', 'waffle', array['waffle','waffles']::text[], 320, 2.5, 1, array['gluten','lactose','acucar','ovo']::text[], 'Waffle de aveia com frutas e iogurte grego por cima.', 'Massa quadriculada que segura calda em cada buraco. Engenharia do açúcar.', 'RJ', 'base'),
  ('Macaron', 'macaron', array['macaron','macarons']::text[], 160, 2, 0.5, array['acucar','ovo']::text[], 'Dois macarons com chá sem açúcar: degustação, não caixa inteira.', 'Bolachinha francesa colorida de açúcar e amêndoa. Pequena, cara e calórica.', 'RJ', 'base'),
  ('Sopa agripicante', 'sopa agripicante', array['sopa agripicante','hot and sour soup']::text[], 180, 6.5, 1.5, array['ovo','sodio']::text[], 'Já é leve: o problema é só o sódio do caldo.', 'Caldo chinês apimentado com tofu e cogumelos. Leveza com personalidade.', 'RJ', 'base'),
  ('Ovos rancheros', 'ovos rancheros', array['ovos rancheros','huevos rancheros']::text[], 480, 5.5, 2, array['ovo','gluten','lactose']::text[], 'Sem a tortilha frita e com feijão preto simples do lado.', 'Ovo frito sobre tortilha com molho de tomate apimentado. Café da manhã mexicano sem timidez.', 'RJ', 'base'),
  ('Sanduíche de lagosta', 'sanduiche de lagosta', array['sanduíche de lagosta','lobster roll']::text[], 550, 4, 2.5, array['gluten','peixe','lactose']::text[], 'Lagosta com iogurte temperado em vez de maionese, no pão integral.', 'Lagosta na maionese dentro de pão brioche amanteigado. Luxo que pesa.', 'RJ', 'base'),
  ('Macarrão com queijo', 'macarrao com queijo', array['macarrão com queijo','mac and cheese','macaroni and cheese']::text[], 600, 3, 2, array['gluten','lactose','sodio']::text[], 'Molho de couve-flor batida com queijo light engana a família inteira.', 'Massa nadando em molho de queijo. Conforto americano em estado puro.', 'RJ', 'base'),
  ('Purê de batata', 'pure de batata', array['purê de batata','mashed potato']::text[], 220, 5.5, 1, array['lactose']::text[], 'Purê com leite desnatado e um fio de azeite em vez de manteiga.', 'Batata amassada cremosa: acompanhamento inocente até entrar a manteiga.', 'RJ', 'base')
on conflict (nome_normalizado) do nothing;

-- Conferencia rapida (deve mostrar o total de pratos da base)
select count(*) as pratos_na_base from public.pratos where origem = 'base';
