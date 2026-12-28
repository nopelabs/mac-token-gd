# mac-token-gd

Instala no Mac o programa que faz funcionar o token G&D (StarSign), usado em certificados digitais A3 da Valid, Certisign, Soluti e outras certificadoras.

O programa se chama SafeSign, é da A.E.T. Europe e é distribuído pela G+D. Este instalador baixa o pacote do [site da G+D](https://safesign.gdamericadosul.com.br/Mac), confere e instala. O SafeSign não faz parte deste repositório.

Projeto independente, sem vínculo com a G+D, a A.E.T. Europe ou as certificadoras.

![Instalação no Terminal, do download ao diagnóstico do token](instalacao.gif)

*Gravação com o download acelerado.*

## Instalar

Requer macOS 12.6 ou mais recente e uma conta de administrador. Se você usa o Mac com uma conta comum, instale pela de administrador e depois rode o instalador de novo na sua.

No Terminal:

```sh
cd ~ &&
curl -fsSLO https://raw.githubusercontent.com/nopelabs/mac-token-gd/main/instalar-token.sh &&
chmod +x instalar-token.sh &&
./instalar-token.sh
```

O download leva uns 10 minutos, porque o servidor da G+D é lento e derruba conexões. O instalador retoma de onde parou, inclusive se for interrompido e rodado de novo.

Se preferir baixar pelo navegador, digite `./instalar-token.sh --arquivo`, dê um espaço, arraste o arquivo baixado para o Terminal e tecle Enter.

## Usar

Conecte o token e abra o site no Safari, Chrome ou Firefox. O macOS pede o PIN do token.

- **Emparelhamento:** se o macOS perguntar se você quer emparelhar o SmartCard, cancele. Isso serve para entrar no Mac com o token, e o fabricante do SafeSign recomenda não fazer.
- **Trocar o PIN ou ver o certificado:** abra o `tokenadmin`, em Aplicativos. Feche-o depois, porque aberto ele atrapalha os outros programas.
- **Programas que pedem um módulo PKCS#11:** use `/Applications/tokenadmin.app/Contents/Frameworks/libaetpkss.dylib`.

## Quando não funciona

```sh
./instalar-token.sh diagnostico
```

Confere o programa, a extensão do macOS, a porta USB, o leitor e o token, nessa ordem, e diz o que fazer no ponto que falhar. Não mostra dados do certificado.

Se tudo passar e um site ainda recusar o certificado, o problema costuma estar no site ou no assinador que ele usa: nem todos aceitam token no Mac.

Para o PJe, é preciso também o PJeOffice Pro: veja o [mac-pjeoffice](https://github.com/nopelabs/mac-pjeoffice).

Mantenha o `tokenadmin` em `/Applications`. Em outra pasta, ele falha com `Unable to load libaetpkss.dylib`.

## Desinstalar

```sh
./instalar-token.sh desinstalar
```

O certificado continua no token.

## O que o instalador confere

Antes de instalar, ele exige que o SafeSign:

- tenha a assinatura digital da A.E.T. Europe, intacta;
- tenha sido verificado pela Apple (notarização).

A licença do SafeSign pode ser lida antes da instalação, em português: digite `l` quando ele perguntar.

## Testado

| macOS | Mac | SafeSign | Situação |
| --- | --- | --- | --- |
| 27.3.1 | Apple | 4.8.0 | Funciona: login no gov.br e gerenciador do token. |
| 27.3 | Apple | 4.8.0 | Instala e abre em sistema limpo. Sem teste com token. |
| 26.6.2 | Apple | 4.8.0 | Instala e abre em sistema limpo. Sem teste com token. |

Ainda não foi testado em Mac com Intel nem no macOS 12 a 15.

## Licença

MIT, para o instalador. O SafeSign tem licença própria.
