# Pruebas de las funciones posteriores a la entrega v1.6.2+20

Estas pruebas cubren lo agregado después de la entrega académica del
1 de diciembre de 2026 (informe técnico: 396 tests en `test/`):

- Biblioteca de ejercicios con fotos, buscador y editor de rutinas.
- "Crear con IA" (generador con Gemini + respaldo por reglas).
- Plan semanal que respeta los días elegidos.
- Cronómetro para ejercicios por tiempo y "Tu progreso" según tipo.
- Historial con calendario y cambio de ejercicio durante la sesión.

Se mantienen separadas de `test/` para que la suite documentada en el informe
siga siendo la misma. Para ejecutarlas:

```
flutter test test_rutinas
```

Para ejecutar todo (entrega + funciones nuevas):

```
flutter test test test_rutinas
```
