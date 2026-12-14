# Pode Comer? 🍽️

App divertido em que um juiz abusado responde se você pode comer aquilo — por texto ou por foto — de acordo com o seu objetivo: emagrecer, ganhar massa, manter ou comer melhor.

É uma brincadeira com fundo de verdade: não substitui um nutricionista.

## Como funciona

- **Foto**: a foto vai pra uma IA de visão (Gemini) identificar o prato e os ingredientes. Só comida, sem rosto nem documento, por favor.
- **Banco de pratos**: o veredito, a nota, as calorias e a zoação vêm de um catálogo de pratos brasileiros no Supabase, começando pelo Rio de Janeiro.
- **Aprendizado**: as perguntas são registradas (sem dados pessoais) pra gente descobrir quais pratos faltam no catálogo.

## Estrutura

- `index.html` — o app inteiro, publicado no GitHub Pages.
- `supabase/schema.sql` — tabelas de pratos, sugestões, consultas e moderadores, com a carga inicial de pratos.
- `supabase/functions/identificar_prato/index.ts` — Edge Function que chama a IA de visão. A chave da IA fica nos secrets do Supabase, nunca neste repositório.

## Rodando localmente

Abra o `index.html` no navegador. Sem internet, o app usa o catálogo embutido como reserva.

Feito por Fabio Gabriel (Code is Cool BR) com ajuda do Muse.
