import { describe, it, expect } from 'vitest';
import jsyaml from 'js-yaml';
import {
  PLACEHOLDER,
  stripPlaceholders,
  stripToMinimal,
} from '../js/hooks/yaml_utils.js';

// Helpers

/** Return true if the string contains the literal text '[...]'. */
const hasPlaceholder = s => s.includes('[...]');

// A representative expanded template (mirrors what the server produces) used
// by tests that need a realistic multi-section input.
const SAMPLE_EXPANDED = [
  '#cloud-config',
  '',
  'hostname: [...]',
  'fqdn: [...]',
  'locale: [...]',
  'timezone: [...]',
  '',
  'manage_etc_hosts: [...]',
  'manage_resolv_conf: [...]',
  'ssh_pwauth: [...]',
  '',
  'final_message: [...]',
  'password: [...]',
  '',
  'packages:',
  '  - [...]',
  'package_update: [...]',
  'package_upgrade: [...]',
  'package_reboot_if_required: [...]',
  '',
  'runcmd:',
  '  - [...]',
  '',
  'bootcmd:',
  '  - [...]',
  '',
  'ntp:',
  '  enabled: [...]',
  '  ntp_client: [...]',
  '  servers:',
  '    - [...]',
].join('\n');


// stripToMinimal

describe('stripToMinimal', () => {
  it('returns empty string for blank / whitespace input', () => {
    expect(stripToMinimal('')).toBe('');
    expect(stripToMinimal('   \n  \n')).toBe('');
  });

  it('preserves the #cloud-config header comment', () => {
    const result = stripToMinimal('#cloud-config\nhostname: myserver');
    expect(result).toMatch(/^#cloud-config/);
  });

  it('removes scalar placeholder lines', () => {
    const input = '#cloud-config\nhostname: myserver\nfqdn: [...]';
    const result = stripToMinimal(input);
    expect(result).toContain('hostname: myserver');
    expect(result).not.toContain('fqdn');
  });

  it('removes list-item placeholder lines', () => {
    const input = '#cloud-config\nruncmd:\n  - echo hello\n  - [...]';
    const result = stripToMinimal(input);
    expect(result).toContain('- echo hello');
    expect(result).not.toContain('[...]');
  });

  it('removes a parent key whose only children are placeholders', () => {
    const input = '#cloud-config\nhostname: myserver\ndisk_setup:\n  /dev/sda:\n    table_type: [...]\n    overwrite: [...]';
    const result = stripToMinimal(input);
    expect(result).toContain('hostname: myserver');
    expect(result).not.toContain('disk_setup');
    expect(result).not.toContain('/dev/sda');
  });

  it('keeps a parent key that has at least one real child', () => {
    const input = '#cloud-config\nchpasswd:\n  expire: true\n  users:\n    - name: [...]';
    const result = stripToMinimal(input);
    expect(result).toContain('chpasswd');
    expect(result).toContain('expire: true');
    expect(result).not.toContain('users');
  });

  it('removes the entire users block when all fields are placeholders', () => {
    const input = [
      '#cloud-config',
      'users:',
      '  - name: [...]',
      '    shell: [...]',
    ].join('\n');
    const result = stripToMinimal(input);
    expect(result).not.toContain('users');
  });

  it('does not produce consecutive blank lines', () => {
    const result = stripToMinimal(SAMPLE_EXPANDED);
    expect(result).not.toMatch(/\n\n\n/);
  });

  it('produces empty (or header-only) output from a fully-placeholder template', () => {
    const result = stripToMinimal(SAMPLE_EXPANDED);
    const withoutComment = result.replace(/^#cloud-config\s*/, '').trim();
    expect(withoutComment).toBe('');
  });

  it('removes the ntp block when all fields are placeholders', () => {
    const input = [
      '#cloud-config',
      'hostname: myserver',
      '',
      'ntp:',
      '  enabled: [...]',
      '  ntp_client: [...]',
      '  servers:',
      '    - [...]',
    ].join('\n');
    const result = stripToMinimal(input);
    expect(result).toContain('hostname: myserver');
    expect(result).not.toContain('ntp');
  });

  it('preserves blank lines between groups when both groups have real content', () => {
    const input = [
      '#cloud-config',
      '',
      'hostname: myserver',
      'fqdn: [...]',
      '',
      'manage_etc_hosts: true',
      'ssh_pwauth: [...]',
    ].join('\n');
    const result = stripToMinimal(input);
    // Both groups have content ... the blank between them should survive
    expect(result).toContain('hostname: myserver');
    expect(result).toContain('manage_etc_hosts: true');
    expect(result).toMatch(/hostname: myserver\n\nmanage_etc_hosts: true/);
  });

  it('collapses blank lines when one group is entirely stripped', () => {
    const input = [
      '#cloud-config',
      '',
      'hostname: myserver',
      '',
      'manage_etc_hosts: [...]',
      'ssh_pwauth: [...]',
      '',
      'packages:',
      '  - nginx',
    ].join('\n');
    const result = stripToMinimal(input);
    // The manage_etc_hosts / ssh_pwauth group vanishes; no double blank
    expect(result).not.toMatch(/\n\n\n/);
    expect(result).toContain('hostname: myserver');
    expect(result).toContain('nginx');
  });
});


// stripPlaceholders (validation helper)

describe('stripPlaceholders', () => {
  it('converts scalar placeholders to null', () => {
    const result = stripPlaceholders('hostname: [...]');
    expect(result).toContain('hostname: null');
  });

  it('removes list-item placeholder lines', () => {
    const input = 'packages:\n  - nginx\n  - [...]';
    const result = stripPlaceholders(input);
    expect(result).toContain('nginx');
    expect(result).not.toContain('[...]');
  });

  it('produces valid parseable YAML from a fully-placeholder template', () => {
    const cleaned = stripPlaceholders(SAMPLE_EXPANDED);
    expect(() => jsyaml.load(cleaned)).not.toThrow();
  });
});
