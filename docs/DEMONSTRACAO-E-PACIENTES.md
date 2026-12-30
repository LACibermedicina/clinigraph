# Demonstração sem cadastro e contas de pacientes

## Demonstração ("Explorar a demonstração, sem cadastro")
- Abre a mesa com dois casos fictícios (hipertensão e pneumonia) e a análise estatística de cada um.
- Tudo acontece no navegador do visitante: nada é gravado no servidor e a IA fica desligada (sem custo).
- Casos que o visitante criar ficam só naquele navegador. Recarregar a página mantém a demonstração; "Entrar ou criar conta" (no perfil) sai dela.

## Contas de pacientes ("Sou paciente: criar conta")
- Nome ou apelido, e-mail, senha (8+ caracteres) e concordância com o tratamento dos dados de saúde (LGPD, art. 11, I); a data da concordância fica registrada.
- Cada paciente ganha um grupo só dele ("Meu histórico"). A RLS do banco impede que outra pessoa veja ou grave nos casos dele (testado: outro paciente não vê nem consegue criar caso ali).
- Limite de 5 cadastros por hora por endereço IP. E-mail repetido é recusado.
- Para desligar: `CADASTRO_PACIENTES=false` no `/opt/clinigraph/.env` e `systemctl restart clinigraph`.
- Exclusão a pedido do paciente: hoje é feita pelo administrador.
