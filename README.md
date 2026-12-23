<div align="center">

# NossoCRM

**CRM com assistente de IA para equipes de vendas acompanharem contatos, negócios e conversas num só lugar.**

[![Versão](https://img.shields.io/badge/vers%C3%A3o-0.1.0-blue)](CHANGELOG.md)
[![Node](https://img.shields.io/badge/node-%E2%89%A520.9-339933)](https://nodejs.org)
[![Next.js](https://img.shields.io/badge/Next.js-16-black)](https://nextjs.org)
[![Licença proprietária](https://img.shields.io/badge/licen%C3%A7a-propriet%C3%A1ria-lightgrey)](LICENSE)

<img src="docs/fluxo.svg" alt="Mensagens de clientes chegam ao banco Supabase; a equipe usa o NossoCRM na Vercel, que usa a IA Google Gemini" width="760">

</div>

<details>
<summary>Sumário</summary>

- [Por que usar](#por-que-usar)
- [Aviso de risco](#aviso-de-risco)
- [Instalação](#instalação)
- [Atualizar uma instalação que já existe](#atualizar-uma-instalação-que-já-existe)
- [Uso](#uso)
- [Como é testado](#como-é-testado)
- [Se algo não funcionar](#se-algo-não-funcionar)
- [Para desenvolvedores](#para-desenvolvedores)
- [Estrutura do repositório](#estrutura-do-repositório)
- [Limites conhecidos](#limites-conhecidos)
- [Contribuindo](#contribuindo)
- [Licença](#licença)

</details>

## Por que usar

Você vê o funil inteiro num quadro, conversa com clientes pela mesma tela e pede à IA para resumir, analisar e criar negócios.

- **Pipeline em quadro (Kanban)**: arraste negócios entre os estágios, com produtos, campos próprios, tags e atividades.
- **Conversas junto do CRM**: WhatsApp (Z-API, API oficial da Meta ou Evolution), Instagram e e-mail (Resend), com aviso no Telegram quando a IA passa o atendimento para uma pessoa.
- **Aberto para integrar**: [API pública](docs/public-api.md), [webhooks](docs/webhooks.md) e [servidor MCP](docs/mcp.md) para assistentes como o Claude.

Também tem contatos e empresas, importação e exportação em CSV e um resumo diário com as prioridades.

## Aviso de risco

> [!WARNING]
> - Qualquer pessoa com conta no CRM, mesmo sem ser administradora, consegue ler pelo banco as chaves de IA, o token do Telegram e as credenciais dos canais. Convide só gente de confiança.
> - Depois de instalar, desligue o cadastro aberto no Supabase (passo 4 abaixo).
> - Z-API e Evolution não são a API oficial do WhatsApp. O número pode ser bloqueado.
> - A IA pode errar. Dados das conversas são enviados ao Google Gemini.

## Instalação

> [!NOTE]
> Você precisa de contas no [GitHub](https://github.com), na [Vercel](https://vercel.com) e no [Supabase](https://supabase.com), e de uma chave do [Google AI Studio](https://aistudio.google.com/apikey) para a IA.

1. **Copie o projeto**: em [github.com/thaleslaray/nossocrm](https://github.com/thaleslaray/nossocrm), clique em **Fork**.
2. **Publique na Vercel**: **Add New > Project**, escolha o seu fork e clique em **Deploy**. Copie o endereço gerado.
3. **Rode o assistente de instalação**: abra `https://SEU-PROJETO.vercel.app/install`. Informe nome, e-mail, senha e um [token da Vercel](https://vercel.com/account/tokens); depois um token do Supabase. Ele configura o projeto e cria o administrador.
4. **Feche o cadastro aberto**: no Supabase, em **Authentication > Sign In / Providers**, desligue **Allow new users to sign up**. Usuários novos entram por convite.
5. **Ligue a IA**: no CRM, em **Configurações > Central de I.A.**, cole a chave do Google, escolha o modelo e ative.

> [!IMPORTANT]
> O assistente cria só a base do banco e a correção de segurança (que separa os dados por organização). Os recursos de mensagens e outros mais novos precisam dos demais arquivos de `supabase/migrations/`, aplicados em ordem (veja [Limites conhecidos](#limites-conhecidos)). Depois deles, rode de novo `20261223000000_fix_profile_escalation.sql`.

## Atualizar uma instalação que já existe

O assistente não reaplica o banco. Quem instalou antes desta correção precisa:

1. No Supabase, abrir o **SQL Editor** e rodar `supabase/migrations/20261223000000_fix_profile_escalation.sql`.
2. Desligar o cadastro aberto (passo 4 acima).
3. Conferir em **Table Editor > profiles** se só quem deve tem `role = admin`, e apagar contas que você não reconhece. A correção não desfaz o que já foi alterado. Se houver uma organização só, registros antigos sem organização passam para ela.

Depois dela, um usuário criado direto pelo painel do Supabase nasce sem organização. Prefira o convite.

## Uso

Para adicionar pessoas: **Configurações > Equipe > Convidar**. Há dois papéis: administrador (configura tudo) e vendedor (usa o CRM).

Exemplos de pedido ao assistente de IA:

```text
Mostre os negócios parados há mais de 10 dias.
```

```text
Analise o meu pipeline e diga o que precisa de atenção.
```

```text
Crie um negócio de R$ 30.000 para a contato Ana.
```

## Como é testado

| Teste | O que prova |
|---|---|
| [`test/db`](test/db/profileEscalation.test.ts) | Num Postgres em memória: ninguém vira admin sozinho e uma organização não lê nem altera os dados da outra |
| [`test/`](test/) e testes ao lado do código | IA, API pública, telas e regras, sem serviços reais |
| `npm run lint` e `npm run typecheck` | Padrão de código e tipos |
| [`test/simulation/`](test/simulation/) | Roteiro manual de atendimento com serviços reais; exige as suas variáveis de ambiente |

## Se algo não funcionar

| Problema | O que ver |
|---|---|
| Não consigo entrar | Se usou o e-mail e a senha do assistente de instalação |
| A instalação falha | Se os tokens da Vercel e do Supabase estão válidos e se abriu o endereço de produção, não o de preview |
| A IA não responde | Chave preenchida, IA ativa na organização e conta do Google com cota |
| Dados não aparecem | Filtros da tela, seu papel e se as migrations foram aplicadas |

## Para desenvolvedores

Next.js 16, React 19, TypeScript, Supabase (PostgreSQL, Auth e Edge Functions), AI SDK com Google Gemini, Radix UI e Tailwind.

```bash
git clone https://github.com/thaleslaray/nossocrm.git
cd nossocrm
npm install --legacy-peer-deps   # ou: pnpm install
cp .env.example .env.local       # preencha
npm run dev
```

`npm run precheck` roda lint, tipos, testes e build. Guia técnico: [AGENTS.md](AGENTS.md).

## Estrutura do repositório

```text
app/          rotas e telas (Next.js)
features/     módulos por assunto (negócios, contatos, conversas...)
components/   peças de tela compartilhadas
lib/          IA, mensagens, instalador e acesso ao banco
supabase/     migrations e funções que recebem mensagens
test/         testes
docs/         API, webhooks, MCP e notas
```

## Limites conhecidos

- Feito para uma organização por instalação.
- Credenciais guardadas no banco são legíveis por qualquer usuário da organização.
- O assistente de instalação aplica só o esquema base e a correção de segurança. A sequência completa de migrations não roda inteira num banco vazio: algumas falham no teste.
- A correção de segurança foi testada num Postgres em memória, não num projeto Supabase real.

## Contribuindo

Veja [CONTRIBUTING.md](CONTRIBUTING.md). As mudanças estão no [CHANGELOG.md](CHANGELOG.md). Para avisar de uma falha de segurança, veja [SECURITY.md](SECURITY.md).

## Licença

Projeto privado e proprietário, todos os direitos reservados a Thales Laray. Veja [LICENSE](LICENSE).
