# Gerenciamento Mecânica — Banco de dados

RDS PostgreSQL privado compartilhado por ambiente. Este repositório provisiona a instância, databases e papéis, além do Job administrativo de inicialização; os serviços extraídos instalam seus próprios schemas.

## Fontes e arquitetura

[Topologia e propriedade dos recursos da Fase 4](https://github.com/pknfelps/GerenciamentoMecanicaInfraestrutura/blob/c46a44eff6b198a08edb62f0ee91141c5872dcda/docs/arquitetura/topologia.md).

```mermaid
flowchart LR
    BASE["Infraestrutura: rede, EKS e namespace database-init"] -.-> TF["BancoDados: Terraform e Job administrativo"]
    TF --> RDS["Uma instância RDS por ambiente"]
    RDS --- A[("mecanica_atendimento")]
    RDS --- O[("mecanica_os")]
    RDS --- C[("mecanica_catalogo_estoque")]
    RDS --- I[("mecanica_identity")]
    RDS --- L[("mecanica — API legada")]
    AT["Atendimento: Job de schema e runtime próprios"] --> A
    OS["OS: Job de schema e runtime próprios"] --> O
    CE["Catálogo e Estoque: Job de schema e runtime próprios"] --> C
    AUTH["AuthFunction / Serverless"] --> I
    TF -->|"SQL de Identidade e legado"| I
    TF --> L
```

| Fonte | Responsabilidade |
| --- | --- |
| [terraform/rds.tf](terraform/rds.tf) e [network.tf](terraform/network.tf) | RDS PostgreSQL 16.15/db.t3.micro, Single-AZ, 20 GiB gp3, privado/criptografado e SG 5432. |
| [credentials.tf](terraform/credentials.tf) e [ProvisionServiceDatabases.sh](sql/ProvisionServiceDatabases.sh) | Credenciais, databases `mecanica_atendimento`, `mecanica_os`, `mecanica_catalogo_estoque` e papéis init/app separados, sem CONNECT público. |
| [database-init.yaml](k8s/database-init.yaml) e [initialization.tf](terraform/initialization.tf) | Job administrativo, ConfigMap de entrada e Secrets temporários no namespace `database-init`. |
| [InitIdentity.sql](sql/InitIdentity.sql) | Fonte física atual do schema/carga de `mecanica_identity`, domínio funcional de Serverless, aplicada pelo Job administrativo. |
| [Init.sql](sql/Init.sql), [ProvisionApiUser.sql](sql/ProvisionApiUser.sql) e [ProvisionAuthUser.sql](sql/ProvisionAuthUser.sql) | Inicialização e permissões dos databases legado `mecanica` e Identidade. |
| [metadata.tf](terraform/metadata.tf) | Catálogo SSM `database/v2`; não há leitura do estado Terraform de outro proprietário. |

Atendimento, OS e Catálogo e Estoque mantêm seus SQLs e executam Jobs de schema/carga no próprio namespace pelo workflow de deploy. Seus runtimes usam o papel app do respectivo database com TLS e validação de hostname. BancoDados provisiona databases e papéis, mas não administra esses schemas. Pagamento usa somente DynamoDB e não depende de um database neste RDS. O Compositor não possui armazenamento próprio.

O desenho aprovado atribui o schema de Identidade a Serverless; na revisão atual o SQL continua versionado aqui e é aplicado pelo Job deste repositório. Não há cópia SQL sendo obtida de Serverless no provisionamento. A documentação registra essa diferença sem migrar os arquivos. O database `mecanica` e a inicialização legada continuam declarados e não representam um database compartilhado pelos serviços extraídos.

Terraform 1.15.9 e providers fixados no lockfile. A base fornece rede/EKS/namespace por SSM. O banco não expõe HTTP nem tem Dockerfile próprio: o Job usa a imagem oficial PostgreSQL. Contratos HTTP pertencem aos consumidores, identificados na visão geral.

## Execução local

Iniciar PostgreSQL pelo Compose da API e aplicar o SQL em banco vazio, ajustando usuário/porta/database:

~~~bash
psql -h localhost -p 5432 -U postgres -d postgres -W -X -v ON_ERROR_STOP=1 --single-transaction -f sql/Init.sql
~~~

Digitar a senha no prompt. Para ensaio do SQL de identidade, criar um database vazio dedicado e aplicar InitIdentity.sql com as mesmas opções de psql. O Job AWS preenche o marcador de cada database. Usar bancos vazios em novas inicializações.

## Validação e deploy

~~~bash
terraform -chdir=terraform fmt -check
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform validate
kubectl kustomize k8s
~~~

| Workflow | Responsabilidade |
|---|---|
| [ci](.github/workflows/ci.yml) | Valida Terraform/Kustomize em PR, sem provisionar |
| [database-provision](.github/workflows/database-provision.yml) | Plano salvo → aprovação → apply; aguarda o Job, remove Secrets temporários e publica initialized para os dois esquemas |
| [database-destroy](.github/workflows/database-destroy.yml) | Confere Gateway, workloads, funções e rede antes do plano e novamente antes do apply; confirma RDS, subnet group e SG removidos |
| [aws-oidc-check](.github/workflows/aws-oidc-check.yml) | Diagnóstico de autenticação OIDC |

database-provision inicia automaticamente por push/merge em develop/hom ou main/prd, mantendo plano salvo → aprovação → apply. O disparo manual permanece disponível; destroy e diagnóstico continuam manuais. AWS_ROLE_ARN nos Environments. Região us-east-1, conta 121754142617. A base deve existir antes do plan do banco. Estados separados por ambiente, locking e aplicação exclusiva do plano aprovado.

Passwords usam recursos ephemeral/write-only; não publicar valores, estados ou TF_LOG. O Job remove suas três credenciais Kubernetes temporárias também em falha. Inicializa somente banco vazio; marcador incompatível interrompe sem reset ou migração automática.

## Ciclo de vida

Provisionar base → banco → Serverless (email antes de auth) → workloads → Gateway. Descartar Gateway/VPC Link → workloads e Auth/Authorizer → Email e sua fila → filas/bancos → base. O banco exige todos os consumidores ausentes e segue plano salvo → aprovação → nova conferência → aplicação do mesmo plano. A fronteira do plano exclui bootstrap, artefatos/imagens e New Relic persistente. Falha de consulta não significa ausência; dependências remanescentes são registradas no resumo e no artefato JSON para retomada.

O workflow fixa a revisão de Infraestrutura que contém as verificações e etapas comuns. Publique essa revisão e aplique bootstrap/base atualizados antes da próxima rodada. A conferência usa uma identidade só de leitura, com acesso aos namespaces necessários, sem ampliar a edição da role do banco. Para confirmar uma remoção já efetuada, use `verify-removal` na Infraestrutura, etapa `postgresql-removed`. [Contrato de descarte](https://github.com/pknfelps/GerenciamentoMecanicaInfraestrutura/blob/develop/operations/environment-removal.md).

skip_final_snapshot=true e ausência de proteção de exclusão refletem banco demonstrativo descartável. O destroy perde cadastros, OSs, histórico e desafios; não há preservação automática por snapshot final. Recursos persistentes do bootstrap têm ciclo independente.

## Gates de prontidão da subida

Os contratos da REQ-09-12 distinguem base, dados, aplicações e entrada pública e bloqueiam o avanço diante de dependência incompleta ou de outra revisão. [Alterações deste proprietário, integração e aceite em Hom](docs/evidencias/req-09-12-prontidao.md).

## Coordenação do ciclo de ambiente

A [preparação da REQ-08-10](docs/evidencias/req-08-10-coordenacao.md) integra as entradas proprietárias ao coordenador com revisão congelada e trava global. O aceite integrado fica para o próximo ciclo autorizado de Hom.
