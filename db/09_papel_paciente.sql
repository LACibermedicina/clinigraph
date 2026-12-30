-- Papel de paciente (cadastro próprio). Fica sozinho neste arquivo porque um valor novo de enum
-- só pode ser usado depois que a transação que o criou termina.
alter type app_role add value if not exists 'paciente';
