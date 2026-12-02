export function createStaffAccess({ client, rpc, onAccept, onExit }) {
  const shell = document.querySelector('.fleet-shell');
  const gate = document.createElement('section');
  gate.className = 'xrm-staff-gate';
  gate.hidden = true;
  gate.setAttribute('aria-label', 'Acesso ao XRMOVI');
  document.body.append(gate);

  function setGate(heading, description) {
    gate.innerHTML = `<div class="xrm-staff-card">
      <img class="xrm-staff-brand" src="/assets/xrmovi-logo-oficial.svg?v=20261110-v2" alt="XRMOVI" width="168" height="56">
      <h1 tabindex="-1"></h1><p class="xrm-staff-intro"></p><div class="xrm-staff-gate-content"></div>
      <button type="button" class="fleet-button xrm-staff-signout">Sair da conta</button>
    </div>`;
    gate.querySelector('h1').textContent = heading;
    gate.querySelector('.xrm-staff-intro').textContent = description;
    gate.querySelector('.xrm-staff-signout').onclick = () => void onExit();
    gate.hidden = false;
    if (shell) shell.inert = true;
    gate.querySelector('h1').focus();
    return gate.querySelector('.xrm-staff-gate-content');
  }

  function closeGate() {
    gate.hidden = true;
    gate.replaceChildren();
    if (shell) shell.inert = false;
  }

  function showPassword({ expired, email }) {
    const content = setGate(expired ? 'Sua senha temporária expirou' : 'Boas-vindas ao XRMOVI',
      expired ? 'Peça ao gestor uma nova senha temporária para recuperar o acesso à empresa.'
        : 'Defina uma senha pessoal antes de abrir os recursos da sua empresa.');
    if (email) {
      const account = document.createElement('p');
      account.className = 'xrm-staff-email';
      account.textContent = email;
      content.append(account);
    }
    if (expired) return;
    const form = document.createElement('form');
    form.className = 'xrm-staff-form';
    form.innerHTML = `<label>Nova senha
      <input name="password" type="password" autocomplete="new-password" minlength="8" required>
    </label>
    <label>Confirme a nova senha
      <input name="confirmation" type="password" autocomplete="new-password" minlength="8" required>
    </label>
    <div class="xrm-staff-password-options">
      <button type="button" class="fleet-button" aria-pressed="false">Mostrar senhas</button>
      <span class="xrm-staff-strength">Use pelo menos oito caracteres.</span>
    </div>
    <meter class="xrm-staff-meter" min="0" max="4" value="0" aria-label="Força da nova senha"></meter>
    <p class="xrm-staff-message" role="status" aria-live="polite"></p>
    <button class="fleet-button primary" type="submit">Salvar e entrar novamente</button>`;
    content.append(form);
    const password = form.elements.password;
    const confirmation = form.elements.confirmation;
    const toggle = form.querySelector('button[aria-pressed]');
    const strength = form.querySelector('.xrm-staff-strength');
    const meter = form.querySelector('meter');
    const message = form.querySelector('.xrm-staff-message');
    const submit = form.querySelector('[type="submit"]');

    toggle.onclick = () => {
      const visible = password.type === 'password';
      password.type = confirmation.type = visible ? 'text' : 'password';
      toggle.textContent = visible ? 'Ocultar senhas' : 'Mostrar senhas';
      toggle.setAttribute('aria-pressed', String(visible));
    };
    password.addEventListener('input', () => {
      const value = password.value;
      const diversity = [/[a-z]/i, /[0-9]/, /[^\p{L}\p{N}]/u].filter(pattern => pattern.test(value)).length;
      const score = value.length < 8 ? Number(value.length > 0) : Math.min(4, 1 + diversity + Number(value.length >= 12));
      meter.value = score;
      strength.textContent = ['Use pelo menos oito caracteres.', 'Senha curta', 'Senha básica', 'Senha boa', 'Senha forte'][score];
    });
    form.onsubmit = async event => {
      event.preventDefault();
      message.textContent = '';
      if (password.value.length < 8 || new TextEncoder().encode(password.value).length > 72) {
        message.textContent = 'Informe oito caracteres ou mais, dentro do limite aceito pela autenticação.';
        return;
      }
      if (password.value !== confirmation.value) {
        message.textContent = 'As senhas precisam coincidir.';
        confirmation.focus();
        return;
      }
      submit.disabled = true;
      try {
        const { data, error } = await client.functions.invoke('xrmovi-staff-access', {
          body: { action: 'rotate', password: password.value, confirm_password: confirmation.value },
        });
        if (error || data?.status !== 'reauthenticate') {
          const details = error?.context instanceof Response ? await error.context.clone().json().catch(() => null) : null;
          throw new Error(details?.error || 'A alteração ficou pendente. Confira a nova senha e tente novamente.');
        }
        form.reset();
        message.textContent = 'Senha alterada. Entre novamente com a nova senha.';
        await onExit({ passwordChanged: true });
      } catch (error) {
        message.textContent = error.message;
      } finally {
        submit.disabled = false;
      }
    };
    password.focus();
  }

  function showInvites(invitations, { standAlone = false } = {}) {
    const banner = document.getElementById('xrm-staff-invitations');
    if (banner) banner.hidden = true;
    if (!invitations.length) return;
    const target = standAlone
      ? setGate('Convites para sua conta', 'Aceite o vínculo para abrir a empresa com sua própria senha.')
      : banner;
    if (!target) return;
    target.replaceChildren();
    if (!standAlone) {
      const heading = document.createElement('h2');
      heading.textContent = 'Convites para sua conta';
      target.append(heading);
    }
    for (const invite of invitations) {
      const row = document.createElement('div');
      row.className = 'xrm-staff-invitation';
      const name = document.createElement('strong');
      name.textContent = invite.company_name;
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'fleet-button primary';
      button.textContent = 'Aceitar convite';
      const status = document.createElement('p');
      status.setAttribute('role', 'status');
      button.onclick = async () => {
        button.disabled = true;
        status.textContent = '';
        try {
          const result = await rpc('staff_accept_invite', { p_invite: invite.id });
          closeGate();
          await onAccept(result?.company_id || invite.company_id);
        } catch (error) {
          status.textContent = error.message || 'Não foi possível aceitar o convite.';
        } finally {
          button.disabled = false;
        }
      };
      row.append(name, button, status);
      target.append(row);
    }
    target.hidden = false;
  }

  return {
    closeGate, showInvites, showPassword,
    showUnavailable: () => setGate('Acesso à empresa indisponível',
      'Converse com o gestor da empresa para verificar o seu vínculo.'),
  };
}
