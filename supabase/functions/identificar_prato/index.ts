// Pode Comer? — Edge Function "identificar_prato"
// Recebe uma foto (base64) OU um texto com o nome de um prato, pergunta ao
// Gemini o que é e devolve JSON no mesmo formato nos dois modos.
// Nada é gravado em lugar nenhum: foto e texto só passam pela memória.
//
// Requer o secret GEMINI_API_KEY em Edge Functions > Secrets.
// No deploy pelo dashboard, DESLIGUE "Verify JWT": o app chama com a chave
// publicável (sb_publishable_...), que não é um JWT. A função exige o header
// apikey presente como barreira mínima.

import 'jsr:@supabase/functions-js/edge-runtime.d.ts';

const CORS_HEADERS: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Headers':
    'authorization, apikey, content-type, x-client-info',
  'Access-Control-Max-Age': '86400',
};

// ~4 MB de base64 (foto de ~3 MB). O app reduz a foto antes de enviar.
const MAX_BASE64_CHARS = 4 * 1024 * 1024;
const MAX_TEXTO_CHARS = 120;
const MIMES_ACEITOS = new Set(['image/jpeg', 'image/png', 'image/webp']);
const TIMEOUT_MS = 25_000;

// Modelo econômico com visão e plano gratuito; se der 404 (modelo aposentado
// ou indisponível na conta), tenta o próximo.
const MODELOS = ['gemini-3.5-flash-lite', 'gemini-3.1-flash-lite'];

const FORMATO_JSON = `{"eh_comida": true, "prato": "nome do prato", "ingredientes": ["ingrediente1"], "confianca": 0.9, "kcal_estimado": 500, "saude_estimada": 7, "proteina_estimada": 6, "tags": ["tag1"]}`;

const PROMPT_FOTO = `Você é o identificador de pratos do app brasileiro "Pode Comer?".
Olhe a foto e identifique a comida.

Responda SOMENTE com um objeto JSON válido, sem markdown e sem texto fora dele, neste formato exato:
{"eh_comida": true, "prato": "nome do prato", "ingredientes": ["ingrediente1"], "confianca": 0.9, "kcal_estimado": 500, "saude_estimada": 7, "proteina_estimada": 6, "tags": ["tag1"]}

Regras:
- "prato": nome brasileiro comum e curto do prato (ex.: "frango grelhado com salada", "feijoada completa", "chocotone"). Se for um prato montado com vários itens, nomeie pelo item principal acompanhado do resto.
- "ingredientes": só o que aparece visivelmente na foto, em português, no máximo 10 itens. Não invente ingrediente que não dá pra ver.
- "confianca": número de 0 a 1, sua certeza na identificação.
- "kcal_estimado": estimativa de calorias da porção mostrada na foto.
- "saude_estimada": nota de 0 a 10 do quão saudável é o prato (10 = muito saudável).
- "proteina_estimada": nota de 0 a 10 da quantidade de proteína (10 = muita proteína).
- "tags": até 6 etiquetas curtas em português, sem acento (ex.: "frango", "salada", "fritura", "doce", "chocolate", "massa", "peixe", "vegetariano").
- Se a foto NÃO mostrar comida nem bebida, responda {"eh_comida": false, "prato": "", "ingredientes": [], "confianca": 0, "kcal_estimado": 0, "saude_estimada": 0, "proteina_estimada": 0, "tags": []}.`;

function promptTexto(termo: string): string {
  return `Você é o identificador de pratos do app brasileiro "Pode Comer?".
A pessoa escreveu o nome de uma comida e o app não encontrou esse prato no catálogo. Interprete o termo como comida brasileira.

Termo escrito pela pessoa: "${termo}"

Responda SOMENTE com um objeto JSON válido, sem markdown e sem texto fora dele, neste formato exato:
${FORMATO_JSON}

Regras:
- "prato": nome brasileiro comum e curto do prato (ex.: "gelatina", "bolo de cenoura com chocolate"). Corrija grafia óbvia e interprete gíria ou nome regional pelo prato mais provável.
- "ingredientes": ingredientes típicos desse prato no Brasil, em português, no máximo 10 itens. Só os característicos, sem inventar variação exótica.
- "confianca": número de 0 a 1, sua certeza de que entendeu o termo.
- "kcal_estimado": estimativa honesta de calorias de uma porção comum desse prato.
- "saude_estimada": nota de 0 a 10 do quão saudável é o prato (10 = muito saudável).
- "proteina_estimada": nota de 0 a 10 da quantidade de proteína (10 = muita proteína).
- "tags": até 6 etiquetas curtas em português, sem acento (ex.: "doce", "fritura", "massa", "frango", "salada", "vegetariano").
- Se o termo NÃO for comida nem bebida, responda {"eh_comida": false, "prato": "", "ingredientes": [], "confianca": 0, "kcal_estimado": 0, "saude_estimada": 0, "proteina_estimada": 0, "tags": []}.`;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS_HEADERS, 'Content-Type': 'application/json' },
  });
}

function erroAmigavel(status: number, mensagem: string): Response {
  return jsonResponse({ erro: mensagem }, status);
}

interface Identificacao {
  eh_comida: boolean;
  prato: string;
  ingredientes: string[];
  confianca: number;
  kcal_estimado: number;
  saude_estimada: number;
  proteina_estimada: number;
  tags: string[];
}

function numeroLimitado(valor: unknown, min: number, max: number): number {
  const n = typeof valor === 'number' ? valor : Number(valor);
  if (!Number.isFinite(n)) return min;
  return Math.min(max, Math.max(min, n));
}

function listaDeStrings(valor: unknown, maximo: number): string[] {
  if (!Array.isArray(valor)) return [];
  return valor
    .filter((item): item is string => typeof item === 'string')
    .map((item) => item.trim())
    .filter(Boolean)
    .slice(0, maximo);
}

// Valida e normaliza o JSON que veio do modelo; nunca devolve lixo pro app.
function normalizar(bruto: unknown): Identificacao | null {
  if (typeof bruto !== 'object' || bruto === null) return null;
  const obj = bruto as Record<string, unknown>;
  const ehComida = obj.eh_comida === true;
  const prato = typeof obj.prato === 'string' ? obj.prato.trim() : '';
  if (ehComida && !prato) return null;
  return {
    eh_comida: ehComida,
    prato,
    ingredientes: listaDeStrings(obj.ingredientes, 10),
    confianca: numeroLimitado(obj.confianca, 0, 1),
    kcal_estimado: Math.round(numeroLimitado(obj.kcal_estimado, 0, 5000)),
    saude_estimada: numeroLimitado(obj.saude_estimada, 0, 10),
    proteina_estimada: numeroLimitado(obj.proteina_estimada, 0, 10),
    tags: listaDeStrings(obj.tags, 6),
  };
}

async function chamarGemini(
  modelo: string,
  apiKey: string,
  parts: Array<Record<string, unknown>>,
): Promise<Response> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    return await fetch(
      `https://generativelanguage.googleapis.com/v1beta/models/${modelo}:generateContent`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': apiKey,
        },
        body: JSON.stringify({
          contents: [
            {
              parts,
            },
          ],
          generationConfig: {
            responseMimeType: 'application/json',
            maxOutputTokens: 512,
          },
        }),
        signal: controller.signal,
      },
    );
  } finally {
    clearTimeout(timer);
  }
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method === 'OPTIONS') {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (req.method !== 'POST') {
    return erroAmigavel(405, 'Método não permitido. Use POST.');
  }

  // Barreira mínima: o app sempre manda a chave publicável no header apikey.
  const apikey = req.headers.get('apikey');
  if (!apikey) {
    return erroAmigavel(401, 'Faltou a chave de acesso do app.');
  }

  const geminiKey = Deno.env.get('GEMINI_API_KEY');
  if (!geminiKey) {
    console.error('GEMINI_API_KEY não configurada nos secrets.');
    return erroAmigavel(
      500,
      'A identificação por IA ainda não está configurada.',
    );
  }

  let corpo: Record<string, unknown>;
  try {
    corpo = (await req.json()) as Record<string, unknown>;
  } catch {
    return erroAmigavel(400, 'Pedido inválido: esperava JSON.');
  }

  const imagemBase64 =
    typeof corpo.imagem_base64 === 'string' ? corpo.imagem_base64 : '';
  const mimeType =
    typeof corpo.mime_type === 'string' ? corpo.mime_type.toLowerCase() : '';
  const texto = typeof corpo.texto === 'string' ? corpo.texto.trim() : '';

  let parts: Array<Record<string, unknown>>;
  if (imagemBase64) {
    if (imagemBase64.length > MAX_BASE64_CHARS) {
      return erroAmigavel(413, 'Foto muito grande. Tenta uma foto menor.');
    }
    if (!MIMES_ACEITOS.has(mimeType)) {
      return erroAmigavel(
        415,
        'Formato de foto não aceito. Use JPEG, PNG ou WebP.',
      );
    }
    parts = [
      { text: PROMPT_FOTO },
      { inline_data: { mime_type: mimeType, data: imagemBase64 } },
    ];
  } else if (texto) {
    if (texto.length > MAX_TEXTO_CHARS) {
      return erroAmigavel(400, 'Texto muito longo. Escreve só o nome do prato.');
    }
    parts = [{ text: promptTexto(texto) }];
  } else {
    return erroAmigavel(400, 'Faltou a foto ou o nome do prato.');
  }

  let ultimaFalha: Response | null = null;

  for (const modelo of MODELOS) {
    let resposta: Response;
    try {
      resposta = await chamarGemini(modelo, geminiKey, parts);
    } catch (e) {
      const abortado = e instanceof DOMException && e.name === 'AbortError';
      console.error(`Falha de rede/timeout no modelo ${modelo}:`, e);
      return erroAmigavel(
        504,
        abortado
          ? 'A IA demorou demais pra responder. Tenta de novo.'
          : 'Não consegui falar com a IA agora. Tenta de novo.',
      );
    }

    if (resposta.status === 404) {
      // Modelo aposentado/indisponível nesta conta: tenta o próximo.
      console.error(`Modelo ${modelo} retornou 404, tentando fallback.`);
      ultimaFalha = resposta;
      continue;
    }

    if (resposta.status === 429) {
      return erroAmigavel(
        429,
        'Muita gente usando a IA agora. Espera um minutinho e tenta de novo.',
      );
    }

    if (!resposta.ok) {
      console.error(`Gemini retornou ${resposta.status} no modelo ${modelo}.`);
      return erroAmigavel(
        502,
        'A IA não conseguiu identificar agora. Tenta de novo.',
      );
    }

    let dados: Record<string, unknown>;
    try {
      dados = (await resposta.json()) as Record<string, unknown>;
    } catch {
      return erroAmigavel(502, 'A IA respondeu de um jeito estranho. Tenta de novo.');
    }

    const candidatos = dados.candidates as
      | Array<Record<string, unknown>>
      | undefined;
    const conteudo = candidatos?.[0]?.content as
      | Record<string, unknown>
      | undefined;
    const partes = conteudo?.parts as
      | Array<Record<string, unknown>>
      | undefined;
    const texto = partes
      ?.map((parte) => (typeof parte.text === 'string' ? parte.text : ''))
      .join('')
      .trim();

    if (!texto) {
      return erroAmigavel(
        502,
        'A IA não conseguiu identificar. Tenta de novo, com foto mais de perto ou nome mais simples.',
      );
    }

    let bruto: unknown;
    try {
      bruto = JSON.parse(texto);
    } catch {
      console.error('JSON do modelo não parseou.');
      return erroAmigavel(502, 'A IA respondeu de um jeito estranho. Tenta de novo.');
    }

    const identificacao = normalizar(bruto);
    if (!identificacao) {
      return erroAmigavel(
        502,
        'A IA não conseguiu identificar. Tenta de novo, com foto mais de perto ou nome mais simples.',
      );
    }

    return jsonResponse(identificacao);
  }

  console.error('Todos os modelos retornaram 404.', ultimaFalha?.status);
  return erroAmigavel(
    502,
    'A identificação por IA está indisponível no momento.',
  );
});
