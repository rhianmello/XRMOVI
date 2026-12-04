const copy: Record<string, { subject: string; lead: string }> = {
  trial: {
    subject: "Seu teste XRMOVI Pro começou",
    lead: "Seu teste Pro dura sete dias. Conheça equipe com permissões, QR Code, documentos e relatórios profissionais. Ao terminar, você pode continuar no XRMOVI Free.",
  },
  paid: {
    subject: "Bem-vindo ao XRMOVI Pro",
    lead: "Sua assinatura dá acesso aos recursos contratados. Consulte a vigência e as opções de renovação em Minha assinatura.",
  },
  default: {
    subject: "Bem-vindo ao XRMOVI",
    lead: "Com o XRMOVI Free, você pode gerenciar uma empresa e cadastrar até três veículos e três motoristas ativos. O Free fica disponível por tempo indeterminado e dispensa cartão.",
  },
};

export function welcomeMessage(accountStatus: unknown) {
  const kind = accountStatus === "trial" ? "trial" :
    accountStatus === "active" || accountStatus === "canceled" ? "paid" : "default";
  const { subject, lead } = copy[kind];
  return {
    subject,
    html: '<div style="font-family:Arial,sans-serif;max-width:620px;margin:auto;color:#17343a;padding:24px">' +
      '<h1 style="color:#08766b">Bem-vindo ao XRMOVI!</h1><p>Seu cadastro foi concluído.</p><p>' + lead + '</p>' +
      '<p><a href="https://xrmovi.com.br/v3/" style="display:inline-block;background:#08766b;color:white;text-decoration:none;padding:13px 20px;border-radius:8px">Acessar XRMOVI</a></p>' +
      '<p>Precisa de ajuda? Escreva para <a href="mailto:suporte@xrmovi.com.br">suporte@xrmovi.com.br</a>.</p></div>',
  };
}
