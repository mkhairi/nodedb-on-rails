# A durable topic with two consumer groups, and a cron schedule. The list
# shows the heartbeat rows the schedule writes. The use case publishes to
# the topic and commits each group's offset on its own.
class TopicsController < ApplicationController
  layout "split"

  before_action :ensure_demo

  def index
    @dispatch = Dispatch.demo
    @dispatch.trim!
    @beats = @dispatch.heartbeats
    @schedule = @dispatch.schedule_row
    @pending = @dispatch.groups.index_with { |group| @dispatch.pending(group) }
  end

  def publish
    error = Dispatch.demo.publish!(params[:message])
    redirect_to topics_path, **(error ? { alert: "Refused: #{error}" } : { notice: "Published to #{Dispatch.demo.topic}." })
  end

  def commit
    group = params[:group].to_s
    error = Dispatch.demo.commit!(group, params[:sequence])
    redirect_to topics_path, **(error ? { alert: "Refused: #{error}" } : { notice: "#{group} committed through message #{params[:sequence].to_i}." })
  end

  private

  def ensure_demo
    Dispatch.demo.ensure!
  rescue StandardError => e
    Rails.logger.warn("TopicsController#ensure_demo: #{e.class}: #{e.message.strip}")
  end
end
