# 🍗 ME MIMEI para Garmin

**Quantos lanches cabem nas calorias que você queimou hoje?**

O ME MIMEI é um app para relógios Garmin (Connect IQ). Ele transforma as calorias ativas do dia em coxinhas, cervejas, tapiocas, cuscuzes e dezenas de outros lanches. Você registra o que comeu no relógio e o saldo atualiza na hora. O app funciona até sem internet.

Este repositório tem o projeto completo e independente:

- **`connectiq/`**: o app do relógio, em Monkey C, para 117 relógios de pulso Garmin de tela redonda.
- **`servidor/`**: um servidor próprio e leve em PHP + MySQL, com a API do relógio, o painel do cardápio e a página "Meu histórico".

![Banner](docs/img/banner.png)

## 📸 Telas do sistema

| Lanche e quantos cabem | Escolha da quantidade |
|:---:|:---:|
| <img src="docs/img/tela-coxinhas.png" width="300"> | <img src="docs/img/menu-quantidade.png" width="300"> |

<details>
<summary>Mais telas</summary>

| Cervejas | Coca-Colas |
|:---:|:---:|
| <img src="docs/img/tela-cervejas.png" width="300"> | <img src="docs/img/tela-coca-colas.png" width="300"> |

| Hoje | Sobre |
|:---:|:---:|
| <img src="docs/img/tela-hoje.png" width="300"> | <img src="docs/img/tela-sobre.png" width="300"> |

</details>

## ✨ Recursos (versão 1.14.0)

- **Quantos cabem:** as calorias ativas do dia viram "0,3x Coxinha", com ícones grandes para telas AMOLED.
- **Sabores e quantidade:** itens agrupados (Tapiocas, Cuscuzes, Sucos…). Você escolhe o sabor e se comeu 1, meia ou 2 porções.
- **Cardápio dentro do app:** os 100 lanches, com ícones, porções e calorias, já vêm no app. Ele abre pronto mesmo sem internet.
- **Sem internet:** o registro fica numa fila no relógio e é enviado depois, sem duplicar.
- **Tela Hoje:** mostra tudo o que foi comido no dia, e dá para apagar qualquer item.
- **Ordem da lista:** cardápio, cabem primeiro ou mais comidos.
- **Glance:** as kcal livres aparecem nos widgets, sem abrir o app.
- **Aviso:** o relógio avisa quando um lanche passa a caber. Pode ser desligado nas configurações do app no Garmin Connect.
- **Meu histórico:** o relógio mostra um código de 8 letras para ver os últimos 7 dias na web, sem login.
- **Sem conta:** quem instala só abre e usa.
- **Português e inglês.**
- **Cardápio pela internet:** lanches novos cadastrados no painel aparecem em todos os relógios, sem nova versão do app.

## 🧱 Estrutura

```
connectiq/
  manifest.xml          aparelhos, permissões e versão
  monkey.jungle
  source/               MeMimeiApp.mc (telas, fila offline, glance, aviso) e Sobre.mc
  resources/            textos em português, ícone, configurações, cardápio embutido (json/) e 100 ícones (drawables/lanches/)
  resources-eng/        textos em inglês
servidor/
  api.php               API do relógio (POST JSON)
  admin.php             painel do cardápio, com senha
  meu.php               histórico de 7 dias pelo código do relógio
  lib.php               banco, cardápio e códigos
  schema.sql            tabelas + cardápio inicial com 100 lanches
  config.example.php    copie para config.php
  icones/               100 ícones PNG
docs/img/               telas e banner
```

## 🚀 Instalação do servidor

Requisitos: PHP 7.4+ (com PDO MySQL) e MySQL 5.7+ ou MariaDB 10.3+, com HTTPS.

1. Copie a pasta `servidor/` para o seu site, por exemplo em `https://seu-dominio.com/me-mimei/`.
2. Crie o banco e importe as tabelas com o cardápio:
   ```bash
   mysql -u root -p -e "CREATE DATABASE me_mimei CHARACTER SET utf8mb4"
   mysql -u root -p me_mimei < schema.sql
   ```
3. Copie `config.example.php` para `config.php` e preencha o banco, a `BASE_URL` e a senha do painel:
   ```bash
   php -r 'echo password_hash("sua-senha", PASSWORD_DEFAULT), "\n";'
   ```
4. Abra `https://seu-dominio.com/me-mimei/admin.php` para gerenciar o cardápio.

O `.htaccess` bloqueia o acesso a `config.php`, `lib.php` e `schema.sql`. Em Nginx, faça o mesmo bloqueio na configuração do site.

## ⌚ Compilar o app do relógio

1. Instale o [Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) (testado com o 9.2.0) e os aparelhos pelo SDK Manager.
2. Em `connectiq/source/MeMimeiApp.mc`, troque `Mimei.URL` e `Mimei.SITE_HISTORICO` pelo endereço do seu servidor.
   O cardápio embutido (`resources/json/cardapio.json`) usa os mesmos `id` do `schema.sql`. Se você mudar o cardápio antes de compilar, gere o JSON e os ícones de novo.
3. Para publicar como app seu, gere um novo `id` no `manifest.xml`, pelo Visual Studio Code: *Monkey C: Edit Application*.
4. Gere uma chave de desenvolvedor (uma vez só). **Guarde bem:** toda atualização na loja precisa ser assinada com a mesma chave.
   ```bash
   openssl genrsa -out developer_key.pem 4096
   openssl pkcs8 -topk8 -inform PEM -outform DER -in developer_key.pem -out developer_key.der -nocrypt
   ```
5. Teste num aparelho:
   ```bash
   monkeyc -d fr165 -f monkey.jungle -y developer_key.der -o bin/MeMimei.prg
   ```
6. Gere o pacote da loja, com todos os aparelhos do manifest:
   ```bash
   monkeyc -e -r -w -f monkey.jungle -y developer_key.der -o bin/MeMimei.iq
   ```

## 📦 Publicar e atualizar na Connect IQ Store

1. Entre em [apps.garmin.com/developer/dashboard](https://apps.garmin.com/developer/dashboard).
2. **Primeira vez:** use *Upload an App*. **Atualização:** abra o app e use *Upload new version*.
3. Envie o `.iq` e preencha as novidades e a descrição em português e inglês, o ícone 512×512, o banner 1440×720 e as capturas.
4. Clique em *Submit for review*.

Depois que a Garmin aprova, quem já tem o app recebe a nova versão automaticamente pelo Garmin Connect. Antes de cada envio, suba a `version` no `manifest.xml` e a constante `Mimei.VERSAO`.

## 🔌 API do relógio

`POST api.php` com JSON:

| Campo | Descrição |
|---|---|
| `aparelho` | identificador do relógio (obrigatório) |
| `versao` | versão do app |
| `kcal` | calorias ativas do dia, calculadas no relógio |
| `pendentes` | `[{lanche, qtd, chave, dia}]`: registros feitos no relógio, inclusive sem internet |
| `acao` | `lanches` (padrão) ou `apagar` com `id` |

A resposta traz `resumo {queimado, comido, saldo}`, `lanches[]`, `hoje[]`, `uso{}`, `recebidas[]` (as chaves gravadas), `codigo` e `dia`.

## 🔒 Privacidade

Sem conta, e-mail ou senha. O servidor guarda só o identificador do aparelho, os lanches registrados e as calorias. Nada é vendido ou compartilhado.

## 👨‍💻 Desenvolvedor

Sistema desenvolvido sob medida por **Alequizao**.

- **E-mail:** alequizao.dev@gmail.com
- **GitHub:** [@alequizao](https://github.com/alequizao)

Quer um sistema como este para o seu negócio? Entre em contato.

---

© 2026 Alequizao · Código proprietário.
Uso, cópia ou redistribuição somente com autorização.
