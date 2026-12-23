# Segurança

## Como avisar de uma falha

**Não abra issue pública.** Use o botão **Report a vulnerability**, na aba [Security](https://github.com/thaleslaray/nossocrm/security) deste repositório. A mensagem chega só para o mantenedor.

Diga o que acontece, como reproduzir e qual versão você usa. **Nunca mande senha, chave ou dado de outra pessoa.**

## O que conta como falha

- Alguém ver ou mudar dados sem ter conta ou de outra organização.
- Um vendedor conseguir fazer o que só o administrador deveria.
- Chave ou senha exposta para quem não tem conta.

## O que não conta

- A leitura de credenciais por usuários da própria organização, já descrita em "Limites conhecidos" no README.
- Falhas na Vercel, no Supabase, no Google ou nos provedores de mensagem.

## Versões cobertas

Só o código mais recente da branch `main`.
