import 'package:flutter/material.dart';

class QsmPasswordField extends StatefulWidget {
  const QsmPasswordField({
    super.key,
    this.controller,
    this.validator,
    this.onSaved,
    this.onFieldSubmitted,
    this.enabled = true,
    this.labelText = 'Mot de passe',
    this.textInputAction,
  });

  final TextEditingController? controller;
  final FormFieldValidator<String>? validator;
  final FormFieldSetter<String>? onSaved;
  final ValueChanged<String>? onFieldSubmitted;
  final bool enabled;
  final String labelText;
  final TextInputAction? textInputAction;

  @override
  State<QsmPasswordField> createState() => _QsmPasswordFieldState();
}

class _QsmPasswordFieldState extends State<QsmPasswordField> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: widget.controller,
        obscureText: !_visible,
        autocorrect: false,
        enableSuggestions: false,
        enabled: widget.enabled,
        validator: widget.validator,
        onSaved: widget.onSaved,
        onFieldSubmitted: widget.onFieldSubmitted,
        textInputAction: widget.textInputAction,
        decoration: InputDecoration(
          labelText: widget.labelText,
          suffixIcon: IconButton(
            tooltip: _visible ? 'Masquer le mot de passe' : 'Afficher le mot de passe',
            icon: Icon(_visible
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined),
            onPressed: () => setState(() => _visible = !_visible),
          ),
        ),
      );
}
