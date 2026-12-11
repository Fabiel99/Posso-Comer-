# Pode Comer?

Um chat que responde se você pode comer aquilo — com uma pitada de abuso.

A pessoa escolhe o seu objetivo corporal, manda uma foto da comida ou escreve o nome dela, e o juiz responde com um veredito, explicando de forma bem abusada (zoando a comida, nunca o corpo da pessoa).

## Como funciona

1. **Escolha o objetivo corporal:** emagrecer, ganhar massa, manter ou comer melhor.
2. **Escolha o nível de abuso do juiz** e informe restrições ou alergias, se tiver.
3. **Pergunte:** tire uma foto da comida (câmera ou galeria) ou escreva o nome dela no chat.
4. **Receba o veredito:** **PODE!**, **NÃO PODE!** ou **COM MODERAÇÃO**, com nota para o seu objetivo, estimativa de calorias e uma sugestão de troca mais esperta.

O histórico e o placar de vereditos ficam salvos na sessão.

## Como abrir

### Opção 1 — direto no navegador

Abra o arquivo `index.html` no navegador.

### Opção 2 — com um servidor local (recomendado)

```bash
python3 -m http.server 8000
```

Depois abra http://localhost:8000 no navegador.

## Identificação da foto

A identificação da foto roda no próprio navegador da pessoa, com um modelo treinado em 101 pratos (Food-101).

- Na primeira foto, o celular baixa o modelo de reconhecimento (uns 33 MB, com o progresso na tela); depois ele fica em cache e fica rápido.
- A foto nunca sai do aparelho.
- Se o modelo errar, o app oferece botões de correção em um toque, incluindo uma lista de comidas brasileiras (coxinha, brigadeiro, feijoada, açaí, pão de queijo…).

## Aviso

Este app dá sugestões de forma divertida e não substitui a orientação de um nutricionista ou profissional de saúde.
