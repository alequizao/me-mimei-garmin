# Histórico de versões — ME MIMEI para Garmin

## 1.14.0 — 17/09/2026
- Cardápio completo dentro do app (`resources/json/cardapio.json` + 100 ícones em `resources/drawables/lanches/`): abre com imagens mesmo sem internet, inclusive na primeira vez.
- Do servidor só é baixado o ícone que mudou depois da versão (compara o nome do arquivo).
- No máximo 6 ícones embutidos ficam na memória ao mesmo tempo (relógios antigos têm pouca RAM).
- O app envia modelo (`partNumber`), idioma, firmware e fuso — nada pessoal.
- Só relógios de pulso de tela redonda: 117 modelos (sem Edge, GPS portáteis nem telas quadradas ou semioctogonais). Pacote `.iq` com ~47 MB.

## 1.13.0 — 17/09/2026
- Funciona sem internet: os registros ficam numa fila no relógio e são enviados depois, com chave única (sem duplicar).
- Tela **Hoje** com o que foi comido no dia, com opção de apagar qualquer item.
- **Ordem da lista**: cardápio, cabem primeiro ou mais comidos.
- **Glance** com as kcal livres e quantas porções do lanche favorito cabem.
- **Aviso em segundo plano** quando um lanche passa a caber (a cada 30 min; desligável nas configurações).
- **Meu histórico**: código de 8 letras no relógio para ver os últimos 7 dias em `meu.php`.
- Textos em inglês (`resources-eng`) e correções de acentuação.
- Removidos o pareamento por código e o login por e-mail/senha.

## 1.12.0 — 17/09/2026
- App sem conta: instalou, abriu e usa. Cardápio único mantido pelo administrador.

## 1.11.0 — 17/09/2026
- Login com e-mail e senha no lugar do código de pareamento (substituída pela 1.12.0).

## 1.10.1 — 17/09/2026
- Manutenção: recompilação sem mudança de funcionamento.

## 1.10.0 — 16/09/2026
- Itens agrupados com nome no plural, escolha de sabor e de quantidade (1, meia ou 2).
- Cardápio com 100 itens: Coca-Cola lata/1 L/2 L, 15 sucos, 4 coxinhas e cervejas redesenhadas.

## 1.9.0 — 16/09/2026
- Sabores por grupo de lanche.

## Até 1.8.0
- Lista de lanches com calorias e saldo do dia (calorias queimadas − comidas).
