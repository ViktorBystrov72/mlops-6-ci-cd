#!/bin/sh
set -eu

STATE_FILE="/state/init.done"
if [ -f "$STATE_FILE" ] && [ -f /etc/gitlab-runner/config.toml ]; then
  echo "GitLab уже инициализирован, пропускаем."
  exit 0
fi

echo "Ожидание готовности GitLab healthcheck"
until [ "$(docker inspect gitlab --format '{{.State.Health.Status}}' 2>/dev/null)" = "healthy" ]; do
  sleep 10
done

echo "Ожидание готовности GitLab Rails"
until docker exec gitlab gitlab-rails runner "puts 'ok'" 2>/dev/null | grep -q ok; do
  sleep 10
done

echo "Проверка пользователя root"
if ! docker exec gitlab gitlab-rails runner "exit(User.exists?(username: 'root') ? 0 : 1)" 2>/dev/null; then
  echo "Ошибка: пользователь root не создан — GitLab установлен некорректно."
  echo "Сбросьте данные и перезапустите: docker compose down -v && docker compose up -d"
  echo "Логи: docker logs gitlab"
  exit 1
fi

if [ ! -f /etc/gitlab-runner/config.toml ]; then
  echo "Регистрация GitLab Runner"
  REGISTRATION_TOKEN="$(docker exec gitlab gitlab-rails runner "puts Gitlab::CurrentSettings.current_application_settings.runners_registration_token")"
  NETWORK="$(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{end}}' gitlab)"
  RUNNER_VOLUME="$(docker volume ls --format '{{.Name}}' | grep gitlab_runner_config | head -1)"

  docker run --rm \
    -v "${RUNNER_VOLUME}:/etc/gitlab-runner" \
    --network "$NETWORK" \
    gitlab/gitlab-runner:latest \
    register \
    --non-interactive \
    --config /etc/gitlab-runner/config.toml \
    --url "http://gitlab" \
    --registration-token "$REGISTRATION_TOKEN" \
    --clone-url "http://gitlab" \
    --executor "docker" \
    --docker-image "python:3.8" \
    --docker-network-mode "$NETWORK" \
    --description "local-docker-runner" \
    --tag-list "docker" \
    --run-untagged=true \
    --locked=false

  if [ ! -f /etc/gitlab-runner/config.toml ]; then
    echo "Ошибка: config.toml runner не создан"
    exit 1
  fi
else
  echo "GitLab Runner уже зарегистрирован"
fi

echo "Создание проекта и CI/CD переменных"
docker exec -i \
  -e MY_LOGIN="$MY_LOGIN" \
  -e MY_PASSWORD="$MY_PASSWORD" \
  -e PROJECT_NAME="$PROJECT_NAME" \
  gitlab gitlab-rails runner - <<'RUBY'
user = User.find_by!(username: 'root')
project_path = "root/#{ENV.fetch('PROJECT_NAME')}"
project = Project.find_by_full_path(project_path)

unless project
  result = Projects::CreateService.new(
    user,
    name: ENV.fetch('PROJECT_NAME'),
    namespace_id: user.namespace.id,
    visibility_level: Gitlab::VisibilityLevel::PUBLIC
  ).execute
  project = result.is_a?(Project) ? result : result.payload[:project]
  raise 'Не удалось создать проект' unless project&.persisted?
end

[
  ['MY_LOGIN', ENV.fetch('MY_LOGIN'), false],
  ['MY_PASSWORD', ENV.fetch('MY_PASSWORD'), true]
].each do |key, value, masked|
  variable = project.variables.find_by(key: key)
  if variable
    variable.update!(value: value, masked: masked)
  else
    project.variables.create!(key: key, value: value, masked: masked)
  end
end

puts "PROJECT_ID=#{project.id}"

project.protected_branches.each(&:destroy)
RUBY

echo "Публикация веток master и auto-tests"
git config --global user.email "ci@local.gitlab"
git config --global user.name "GitLab Init"
REPO_URL="http://gitlab/root/${PROJECT_NAME}.git"
AUTH_HEADER="Authorization: Basic $(printf 'root:%s' "$GITLAB_ROOT_PASSWORD" | base64 | tr -d '\n')"

push_branch() {
  branch="$1"
  tmp_repo="/tmp/gitlab-push-${branch}"
  rm -rf "$tmp_repo"
  mkdir -p "$tmp_repo"

  if [ "$branch" = "master" ] && git -C /repo rev-parse --verify master >/dev/null 2>&1; then
    git -C /repo archive master | tar -x -C "$tmp_repo"
  else
    rsync -a \
      --exclude='.git' \
      --exclude='.env' \
      --exclude='.venv' \
      --exclude='venv' \
      --exclude='.idea' \
      --exclude='.pytest_cache' \
      --exclude='__pycache__' \
      /repo/ "$tmp_repo/"
  fi

  cd "$tmp_repo"
  git init -q -b "$branch"
  git add -A
  git commit -qm "CI/CD setup (${branch})"
  git -c "http.extraHeader=${AUTH_HEADER}" push -f "$REPO_URL" "HEAD:refs/heads/${branch}"
}

push_branch master
push_branch auto-tests

echo "Merge Request auto-tests -> master"
docker exec -i \
  -e PROJECT_NAME="$PROJECT_NAME" \
  gitlab gitlab-rails runner - <<'RUBY'
user = User.find_by!(username: 'root')
project = Project.find_by_full_path("root/#{ENV.fetch('PROJECT_NAME')}")
existing = project.merge_requests.opened.find_by(source_branch: 'auto-tests', target_branch: 'master')
unless existing
  MergeRequests::CreateService.new(
    project: project,
    current_user: user,
    params: {
      source_branch: 'auto-tests',
      target_branch: 'master',
      title: 'CI/CD assignment'
    }
  ).execute
end
RUBY

touch "$STATE_FILE"
echo "Инициализация завершена."
echo "GitLab: http://localhost:8080"
echo "Логин: root / ${GITLAB_ROOT_PASSWORD}"
echo "Проект: http://localhost:8080/root/${PROJECT_NAME}"
echo "MR и pipeline должны быть уже созданы."
