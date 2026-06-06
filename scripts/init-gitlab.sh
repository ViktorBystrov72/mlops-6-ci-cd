#!/bin/sh
set -eu

apk add --no-cache git curl rsync >/dev/null

STATE_FILE="/state/init.done"
if [ -f "$STATE_FILE" ]; then
  echo "GitLab уже инициализирован, пропускаем."
  exit 0
fi

echo "Ожидание готовности GitLab Rails"
until docker exec gitlab gitlab-rails runner "puts 'ok'" 2>/dev/null | grep -q ok; do
  sleep 5
done

echo "Регистрация GitLab Runner"
REGISTRATION_TOKEN="$(docker exec gitlab gitlab-rails runner "puts Gitlab::CurrentSettings.current_application_settings.runners_registration_token")"
NETWORK="$(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{end}}' gitlab)"

docker run --rm \
  -v /etc/gitlab-runner:/etc/gitlab-runner \
  --network "$NETWORK" \
  gitlab/gitlab-runner:latest \
  register \
  --non-interactive \
  --config /etc/gitlab-runner/config.toml \
  --url "http://gitlab" \
  --registration-token "$REGISTRATION_TOKEN" \
  --executor "docker" \
  --docker-image "python:3.8" \
  --description "local-docker-runner" \
  --tag-list "docker" \
  --run-untagged=true \
  --locked=false

echo "Создание проекта и CI/CD переменных"
docker exec \
  -e MY_LOGIN="$MY_LOGIN" \
  -e MY_PASSWORD="$MY_PASSWORD" \
  -e PROJECT_NAME="$PROJECT_NAME" \
  gitlab gitlab-rails runner "
    user = User.find_by_username('root')
    project_path = \"root/\#{ENV.fetch('PROJECT_NAME')}\"

    project = Project.find_by_full_path(project_path)
    unless project
      result = Projects::CreateService.new(
        user,
        name: ENV.fetch('PROJECT_NAME'),
        namespace_id: user.namespace.id,
        visibility_level: Gitlab::VisibilityLevel::PUBLIC
      ).execute
      project = result.is_a?(Project) ? result : result.payload[:project]
      raise 'Не удалось создать проект' if project.nil?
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

  puts \"PROJECT_ID=\#{project.id}\"
"

echo "Публикация веток master и auto-tests"
git config --global user.email "ci@local.gitlab"
git config --global user.name "GitLab Init"
REPO_URL="http://root:${GITLAB_ROOT_PASSWORD}@gitlab/root/${PROJECT_NAME}.git"

push_branch() {
  branch="$1"
  tmp_repo="/tmp/gitlab-push-${branch}"
  rm -rf "$tmp_repo"
  mkdir -p "$tmp_repo"
  rsync -a \
    --exclude='.git' \
    --exclude='.venv' \
    --exclude='venv' \
    --exclude='.idea' \
    /repo/ "$tmp_repo/"
  cd "$tmp_repo"
  git init -q -b "$branch"
  git add -A
  git commit -qm "CI/CD setup (${branch})"
  git push -f "$REPO_URL" "HEAD:refs/heads/${branch}"
}

push_branch master
push_branch auto-tests

echo "Merge Request auto-tests -> master"
docker exec \
  -e PROJECT_NAME="$PROJECT_NAME" \
  gitlab gitlab-rails runner "
    user = User.find_by_username('root')
    project = Project.find_by_full_path(\"root/\#{ENV.fetch('PROJECT_NAME')}\")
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
  "

touch "$STATE_FILE"
echo "Инициализация завершена."
echo "GitLab: http://localhost:8080"
echo "Логин: root / ${GITLAB_ROOT_PASSWORD}"
echo "Проект: http://localhost:8080/root/${PROJECT_NAME}"
echo "MR и pipeline должны быть уже созданы."
