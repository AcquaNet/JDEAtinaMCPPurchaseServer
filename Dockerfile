# Build: imagen oficial de Maven con Eclipse Temurin JDK 25 (pom.xml exige java.version=25)
FROM maven:3.9-eclipse-temurin-25 AS build
WORKDIR /app

# Cache de dependencias en su propia capa (solo se re-descarga si cambia el pom.xml)
COPY pom.xml .
RUN mvn -B dependency:go-offline

COPY src ./src
RUN mvn -B clean package -DskipTests

# Runtime: solo JRE, sin toolchain de build
FROM eclipse-temurin:25-jre-jammy
WORKDIR /app

# curl solo para el HEALTHCHECK (no viene instalado en la imagen base)
RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

RUN groupadd --system jdemcp && useradd --system --gid jdemcp --home /app --shell /usr/sbin/nologin jdemcp

COPY --from=build /app/target/*.jar /app/app.jar

# entrypoint.sh: si APP_VERSION esta seteada (stage/prod, ver docker-compose.yml),
# descarga ese jar desde JFrog Artifactory ANTES de arrancar, reemplazando el jar
# horneado arriba -- asi una nueva version de la app no requiere reconstruir esta
# imagen, solo "mvn deploy" + cambiar APP_VERSION en el .env + reiniciar el
# contenedor. Sin APP_VERSION (dev/local con --build), corre el jar horneado tal
# cual, sin tocar la red.
COPY docker/entrypoint.sh /app/entrypoint.sh
# sed: si el checkout es de Windows (CRLF), el shebang queda "/bin/sh\r" y el
# contenedor muere con "exec /app/entrypoint.sh: no such file or directory".
RUN sed -i 's/\r$//' /app/entrypoint.sh && chmod +x /app/entrypoint.sh

# ./data (H2 file DB, identity_mapping) y ./logs (logging.file.name) se montan
# como volumenes en docker-compose para persistir entre reinicios -- hay que
# crearlos y darles dueno ACA, antes del volumen: un named volume nuevo (recien
# creado) copia el contenido/permisos de la imagen en este path la primera vez
# que se monta, pero si el directorio no existe en la imagen, Docker lo crea el
# solo como root al montarlo, y jdemcp (USER de abajo) no puede escribir ahi.
RUN mkdir -p /app/data /app/logs && chown -R jdemcp:jdemcp /app

USER jdemcp
EXPOSE 8080

# MCP_SERVER_PORT (ver docker-compose.yml) resuelve al mismo puerto que
# server.port dentro del contenedor -- fallback 8080 solo para correr esta
# imagen fuera de docker-compose (donde esa variable no llega).
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
    CMD curl -sf http://127.0.0.1:${MCP_SERVER_PORT:-8080}/.well-known/oauth-protected-resource || exit 1

ENTRYPOINT ["/app/entrypoint.sh"]
