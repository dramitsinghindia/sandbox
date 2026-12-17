# GUI Customization & Theming

This guide covers customizing the CAPEv2 web interface for your air-gapped malware analysis lab.

---

## 1. Enterprise Theme

The kit includes a custom Material-styled theme at:
```
gui/themes/default/cape-theme.css
```

### Theme Features

- **Brand colors**: Indigo primary, deep-orange accent
- **Branded navbar**: `[CAPE]` prefix on the brand
- **Status badges**: Color-coded task statuses
- **Air-gap banner class**: `.airgap-banner` for isolation warnings
- **Modern typography**: System font stack for readability

---

## 2. Installing the Theme

Run the theme installer on the air-gapped host after CAPEv2 deployment:

```bash
./gui/theme-install.sh install_theme
```

### What It Does

1. Copies `cape-theme.css` to `CAPE_WEB_DIR/static/css/cape-theme.css`
2. Attempts to auto-inject the `<link>` tag into CAPE's base template (`base.html` or `layout.html`)
3. If auto-injection fails, prints the manual HTML snippet to add

### Manual Installation

If auto-injection fails, add this to your CAPEv2 base template inside `<head>`:

```html
<link rel="stylesheet" href="{{ url_for('static', filename='css/cape-theme.css') }}">
```

---

## 3. Adding an Air-Gap Banner

To visually remind analysts they are in an isolated environment, add this HTML to your CAPEv2 template:

```html
<div class="airgap-banner">
  AIR-GAPPED ENVIRONMENT — NO EXTERNAL NETWORK ACCESS
</div>
```

---

## 4. Customization

Edit `gui/themes/default/cape-theme.css` to match your organization's branding:

```css
:root {
  --cape-primary: #1a237e;      /* Navbar, table headers */
  --cape-secondary: #303f9f;    /* Hover states */
  --cape-accent: #ff6f00;       /* Border, accents */
  --cape-danger: #d32f2f;       /* Error / failure */
  --cape-success: #388e3c;      /* Success / completed */
  --cape-warning: #f9a825;      /* Warning / pending */
}
```

Rebuild and redeploy the bundle to apply theme changes.